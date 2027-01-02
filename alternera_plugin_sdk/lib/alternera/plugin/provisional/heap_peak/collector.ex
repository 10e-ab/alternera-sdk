defmodule Alternera.Plugin.Provisional.HeapPeak.Collector do
  @moduledoc """
  The one process the node's metered steps report their garbage
  collections to (`Plugin.Provisional.HeapPeak`). It owns one trace
  session for as long as it lives and is that session's tracer: putting a
  process under a meter turns the session's `:garbage_collection` trace on
  for that process, and stopping the meter turns it off, each a few
  microseconds. A session per meter cost about 15 ms a step to take down
  (`:trace.session_destroy/1`, measured with 5,300 modules loaded).

  It keeps, per meter, the process watched, the largest size a collection
  reported, how many collections ended (a minor one that went on as a full
  one is one), how many of them were full and the time they took, and a
  monitor of the meter's owner: a meter whose owner goes is dropped and its
  process's trace turned off. A watched process that goes
  keeps its meter, since the peak of a process killed at its limit is read
  after it died.

  Restarted, it has a new session and no meters: a meter started before
  reads 0, and its process, traced on a session that is gone, sends
  nothing.
  """
  use GenServer

  require Logger

  # How long a reading waits for a mark that was sent: microseconds, unless
  # the trace on `mark/1` is gone.
  @mark_wait_ms 100

  @gc_starts [:gc_minor_start, :gc_major_start]
  @gc_ends [:gc_minor_end, :gc_major_end]
  @gc_sizes [
    :heap_block_size,
    :old_heap_block_size,
    :mbuf_size,
    :bin_vheap_size,
    :bin_old_vheap_size
  ]

  @typedoc "What a meter saw."
  @type seen :: %{
          peak_bytes: non_neg_integer(),
          collections: non_neg_integer(),
          full_collections: non_neg_integer(),
          collection_us: non_neg_integer()
        }

  @doc false
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @doc """
  Puts `pid` under the meter `ref` of `owner`, returning once its
  collections are traced.
  """
  @spec watch(reference(), pid(), pid()) :: :ok
  def watch(ref, owner, pid), do: call({:watch, ref, owner, pid}, :ok)

  @doc "Hands the meter `ref` the size of its process, the caller, at its work's end, in bytes."
  @spec now(reference(), non_neg_integer()) :: :ok
  def now(ref, bytes) do
    __MODULE__.mark(ref)
    call({:now, ref, bytes}, :ok)
  end

  @doc """
  Ends the meter `ref`: what it saw and the process it watched; `:none` for
  a meter that watched nothing. What the collector has not received yet is
  not in it.
  """
  @spec stop(reference()) :: {seen(), pid()} | :none
  def stop(ref), do: call({:stop, ref}, :none)

  @doc """
  As `stop/1`, once every collection of the process until now has reached
  the collector. The VM sends trace messages apart from a process's own, so
  a call can overtake them, and `:trace.delivered/2` was seen to answer
  before the last of them about once in 4,000 under load. One process's
  trace messages keep their order, so the process sends one more
  (`mark/1`, at its end or here) and the collector waits for that. A process
  that was killed sent none, and `:trace.delivered/2` has to do. The
  collector serves others meanwhile.
  """
  @spec finish(reference()) :: {seen(), pid()} | :none
  def finish(ref) do
    __MODULE__.mark(ref)
    call({:finish, ref}, :none)
  end

  @doc """
  A call the session traces: made by a watched process, it reaches the
  collector after every collection the process had before it.
  """
  @spec mark(reference()) :: reference()
  def mark(ref), do: ref

  @doc "How many meters are watching a process now."
  @spec watching() :: non_neg_integer()
  def watching, do: call(:watching, 0)

  # A step runs whether its peak is metered or not: without the collector
  # the peak is missing, and the log says why.
  defp call(request, default) do
    GenServer.call(__MODULE__, request)
  catch
    :exit, reason ->
      Logger.warning(
        "HeapPeak.Collector did not answer (#{inspect(reason)}): a step's memory peak is not metered"
      )

      default
  end

  @impl true
  def init(_opts) do
    Process.flag(:trap_exit, true)
    session = :trace.session_create(__MODULE__, self(), [])
    :trace.function(session, {__MODULE__, :mark, 1}, true, [:global])
    # `meters`: ref => %{pid, peak, count, full, ns, mark, from, monitor}; `pids`: pid =>
    # [ref]; `owners`: the owner's monitor => ref; `last`: pid => its last
    # event, `{:started, ns, new?}` or `{:minor_ended, sizes}`; `finishing`:
    # ref => who waits for its reading; `delivered`: the reference of a
    # `:trace.delivered/2` => ref. A meter's `mark` is `:sent` once its
    # process said it ended, `:here` once the collector has it.
    {:ok,
     %{
       session: session,
       meters: %{},
       pids: %{},
       owners: %{},
       last: %{},
       finishing: %{},
       delivered: %{}
     }}
  end

  @impl true
  def handle_call({:watch, ref, owner, pid}, _from, state) do
    monitor = Process.monitor(owner)
    meter = %{pid: pid, peak: 0, count: 0, full: 0, ns: 0, mark: nil, monitor: monitor}
    trace(state.session, pid, true)
    # A collection from before this may still be on its way, for a process
    # another meter watched: it is not this one's.
    meter = Map.put(meter, :from, System.monotonic_time(:nanosecond))

    {:reply, :ok,
     %{
       state
       | meters: Map.put(state.meters, ref, meter),
         pids: Map.update(state.pids, pid, [ref], &[ref | &1]),
         owners: Map.put(state.owners, monitor, ref)
     }}
  end

  def handle_call({:now, ref, bytes}, _from, state) do
    meters = raise_peak(state.meters, ref, bytes)
    {:reply, :ok, %{state | meters: marked(meters, ref, :sent)}}
  end

  def handle_call({:stop, ref}, _from, state) do
    {seen, state} = ended(state, ref)
    {:reply, seen, state}
  end

  def handle_call({:finish, ref}, {asker, _tag} = from, state) do
    case state.meters do
      %{^ref => %{mark: :here}} ->
        {seen, state} = ended(state, ref)
        {:reply, seen, state}

      %{^ref => %{pid: pid, mark: mark}} ->
        state = %{state | finishing: Map.put(state.finishing, ref, from)}

        if mark == :sent or asker == pid do
          Process.send_after(self(), {:overdue, ref}, @mark_wait_ms)
          {:noreply, state}
        else
          delivered = :trace.delivered(state.session, pid)
          {:noreply, %{state | delivered: Map.put(state.delivered, delivered, ref)}}
        end

      _unknown ->
        {:reply, :none, state}
    end
  end

  def handle_call(:watching, _from, state), do: {:reply, map_size(state.meters), state}

  @impl true
  def handle_info({:trace_ts, pid, event, info, ns}, state) when event in @gc_starts do
    state = reported(state, pid, info, ns, & &1)

    # A minor collection that frees too little ends and goes on as a full
    # one: one collection, of two starts and two ends.
    new? = event == :gc_minor_start or Map.get(state.last, pid) != {:minor_ended, sizes(info)}
    {:noreply, remember(state, pid, {:started, ns, new?})}
  end

  def handle_info({:trace_ts, pid, event, info, ns}, state) when event in @gc_ends do
    {began, new?} =
      case state.last do
        %{^pid => {:started, began, new?}} -> {began, new?}
        _began_before_its_meter -> {ns, true}
      end

    count = if new?, do: 1, else: 0
    full = if event == :gc_major_end, do: 1, else: 0

    ended = fn meter ->
      %{meter | count: meter.count + count, full: meter.full + full, ns: meter.ns + ns - began}
    end

    {:noreply,
     state
     |> reported(pid, info, ns, ended)
     |> remember(pid, if(event == :gc_minor_end, do: {:minor_ended, sizes(info)}))}
  end

  def handle_info({:trace_ts, _pid, :call, {__MODULE__, :mark, [ref]}, _ns}, state) do
    if is_map_key(state.finishing, ref),
      do: {:noreply, finished(state, ref)},
      else: {:noreply, %{state | meters: marked(state.meters, ref, :here)}}
  end

  def handle_info({:trace_delivered, _pid, delivered}, state) do
    {ref, delivered} = Map.pop(state.delivered, delivered)
    {:noreply, finished(%{state | delivered: delivered}, ref)}
  end

  # No mark came: this module was loaded anew, which takes the trace off
  # `mark/1`.
  def handle_info({:overdue, ref}, state) when is_map_key(state.finishing, ref) do
    Logger.warning(
      "HeapPeak.Collector waited #{@mark_wait_ms} ms for the end of a step's trace: " <>
        "its garbage collections may be counted short"
    )

    :trace.function(state.session, {__MODULE__, :mark, 1}, true, [:global])
    {:noreply, finished(state, ref)}
  end

  def handle_info({:DOWN, monitor, :process, _owner, _reason}, state) do
    case state.owners do
      %{^monitor => ref} -> {:noreply, drop(state, ref)}
      _unknown -> {:noreply, state}
    end
  end

  def handle_info(_other, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    :trace.session_destroy(state.session)
    :ok
  end

  defp marked(meters, ref, mark) do
    case meters do
      # The trace's mark may be here before the call that says it was sent.
      %{^ref => %{mark: :here}} -> meters
      %{^ref => meter} -> %{meters | ref => %{meter | mark: mark}}
      _unknown -> meters
    end
  end

  # Answers the one who waits for the reading of `ref`.
  defp finished(state, ref) do
    {from, finishing} = Map.pop(state.finishing, ref)
    {seen, state} = ended(%{state | finishing: finishing}, ref)
    if from, do: GenServer.reply(from, seen)
    state
  end

  # What the meter `ref` saw, and the state without it.
  defp ended(state, ref) do
    case state.meters do
      %{^ref => meter} ->
        Process.demonitor(meter.monitor, [:flush])

        seen = %{
          peak_bytes: meter.peak,
          collections: meter.count,
          full_collections: meter.full,
          collection_us: div(meter.ns, 1_000)
        }

        {{seen, meter.pid}, drop(state, ref)}

      _unknown ->
        {:none, state}
    end
  end

  # A collection reported while its meter was being stopped has no meter,
  # and nothing is kept of it.
  defp remember(state, pid, last) do
    if last != nil and is_map_key(state.pids, pid),
      do: %{state | last: Map.put(state.last, pid, last)},
      else: %{state | last: Map.delete(state.last, pid)}
  end

  # A process whose heap is as the minor collection left it has allocated
  # nothing since, so the full one is the same collection going on, here or
  # on a dirty scheduler. (`:mbuf_size` would differ: it counts the event.)
  defp sizes(info), do: {info[:heap_size], info[:old_heap_size], info[:recent_size]}

  # A collection's start or end at `ns`, on every meter its process had then.
  defp reported(state, pid, info, ns, update) do
    bytes = gc_words(info) * :erlang.system_info(:wordsize)

    meters =
      Enum.reduce(Map.get(state.pids, pid, []), state.meters, fn ref, meters ->
        if Map.fetch!(meters, ref).from <= ns,
          do: meters |> raise_peak(ref, bytes) |> Map.update!(ref, update),
          else: meters
      end)

    %{state | meters: meters}
  end

  defp raise_peak(meters, ref, bytes) do
    case meters do
      %{^ref => %{peak: peak} = meter} when bytes > peak ->
        %{meters | ref => %{meter | peak: bytes}}

      _lower_or_unknown ->
        meters
    end
  end

  # The meter forgotten, and its process's trace off when no other meter
  # watches it.
  defp drop(state, ref) do
    {%{pid: pid, monitor: monitor}, meters} = Map.pop!(state.meters, ref)

    state = %{
      state
      | meters: meters,
        owners: Map.delete(state.owners, monitor),
        finishing: Map.delete(state.finishing, ref)
    }

    case List.delete(Map.fetch!(state.pids, pid), ref) do
      [] ->
        trace(state.session, pid, false)
        %{state | pids: Map.delete(state.pids, pid), last: Map.delete(state.last, pid)}

      refs ->
        %{state | pids: Map.put(state.pids, pid, refs)}
    end
  end

  # A process that has exited cannot be traced, and needs no turning off.
  defp trace(session, pid, on?) do
    :trace.process(session, pid, on?, [:garbage_collection, :call, :monotonic_timestamp])
    :ok
  rescue
    ArgumentError -> :ok
  end

  # What `max_heap_size` with `include_shared_binaries` counts, in words.
  defp gc_words(info),
    do: Enum.reduce(@gc_sizes, 0, fn key, sum -> sum + Keyword.get(info, key, 0) end)
end
