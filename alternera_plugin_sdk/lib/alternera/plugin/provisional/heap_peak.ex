defmodule Alternera.Plugin.Provisional.HeapPeak do
  @moduledoc """
  Provisional: added for the runner and Script, and a change to it needs a
  changelog line but no new major (the repository's `CHANGELOG.md`).

  The most memory a step's process reached, as its heap limit
  (`StepHeap`, `max_heap_size` with `include_shared_binaries`) counts it:
  the heap's blocks, the old heap's, the heap fragments and the
  reference-counted binaries the process holds. The BEAM keeps no peak, and
  a reading taken now and then misses a parse that grows and is collected
  in between, so the process's garbage collections are traced and the
  largest size any collection reports, before or after it, is kept, with
  the size when the meter is stopped. The VM checks `max_heap_size` at the
  same collections, so the peak and the limit are the same kind of number.
  The collection the VM kills a process at reports nothing, so the trace
  of a process killed at its limit ends at the collection before, often
  half the limit or less: a caller that knows the process was killed for
  its memory notes the limit as its peak (`note/2`), which the kill shows
  it reached.

  The collections of every metered process go to one process,
  `HeapPeak.Collector`, on one trace session it keeps for the node
  (`:trace.session_create/3`, which leaves any other tracer of a process
  alone): a meter turns that session's trace on for its process and off
  again. A meter is started by the process that waits for the step
  (`start/0`, which costs nothing yet), so a step's process killed at its
  limit still leaves its peak with the collector; the step's process puts
  itself under it first thing (`watch/2`), before it allocates, and the
  waiting process reads the peak with `stop/1`. The collector drops a
  meter on `stop/1`, or when the process that started it goes. A meter
  costs three calls to the collector and a message per collection, a few
  hundred on a step that parses tens of megabytes, so it is started only
  for work on a body over the inline threshold: the runner meters a step
  it runs under a heap limit, the Script sandbox a call that takes in more
  than the threshold (`Plugin.Host.inline_threshold_bytes/0`), and either
  one where the host asks for it (`measure/1`). `watch/2`, `done/1`,
  `stop/1` and `finish/1` take nil, the meter not started, and do nothing.

  A step's peak travels like its reductions (`Reductions`): the process
  that waited notes it (`note/2`), with the limit the process ran under,
  and the runner takes it after the step (`take/0`), so no plugin result
  carries it. Two notes in one step (a step on a held body whose Script
  call ran in a sandbox of its own) keep the larger peak and its limit.

  ## Collections

  The same trace tells how often the process collected garbage, how many of
  the collections were full and how long they took (`finish/1`): what says
  that a step starts with too little memory. They travel beside the peak
  (`note_collections/1`, `take_collections/0`), apart from it since a step
  run in a process that is not its own has collections of its own but no
  peak: the process holds more than the step.

  A host that is asked to meter every step says so in the process that runs
  one (`measure/1`); a plugin that runs its work in a process of its own
  reads it there (`measuring?/0`) and meters that one, whatever it takes in.
  """

  alias Alternera.Plugin.Provisional.HeapPeak.Collector

  @key {__MODULE__, :noted}
  @collections_key {__MODULE__, :collections}
  @measure_key {__MODULE__, :measure}

  @typedoc "A meter (`start/0`); nil where none was started."
  @opaque meter :: {reference(), pid()} | nil

  @typedoc "A step's noted peak and the limit it ran under, in bytes (`take/0`)."
  @type noted :: %{peak_bytes: non_neg_integer(), limit_bytes: pos_integer() | nil}

  @typedoc """
  How often a process collected garbage, how many of those were full, their
  time, and the time spent waiting for the meter (`finish/1`).
  """
  @type collections :: %{
          collections: non_neg_integer(),
          full_collections: non_neg_integer(),
          collection_us: non_neg_integer(),
          metering_us: non_neg_integer()
        }

  @typedoc "What a meter saw (`finish/1`)."
  @type reading :: %{
          peak_bytes: non_neg_integer(),
          collections: non_neg_integer(),
          full_collections: non_neg_integer(),
          collection_us: non_neg_integer(),
          metering_us: non_neg_integer()
        }

  @doc "Starts a meter owned by the calling process; it measures nothing until `watch/2`."
  @spec start() :: meter()
  def start, do: {make_ref(), self()}

  @doc """
  Puts `pid` under `meter`, returning once its collections are traced:
  called by the step's process on itself before it does any work.
  """
  @spec watch(meter(), pid()) :: :ok
  def watch(nil, _pid), do: :ok
  def watch({ref, owner}, pid), do: Collector.watch(ref, owner, pid)

  @doc """
  Hands `meter` the calling process's size now, returning once it has it:
  called by the watched process at the end of its work, since a process
  that never collected garbage reported nothing, and one that has exited
  can no longer be read.
  """
  @spec done(meter()) :: :ok
  def done(nil), do: :ok
  def done({ref, _owner}), do: Collector.now(ref, bytes_now(self()))

  @doc """
  The peak, in bytes, of the process `meter` watched (0 when it watched
  none), and the meter's end.
  """
  @spec stop(meter()) :: non_neg_integer()
  def stop(nil), do: 0

  def stop({ref, _owner}) do
    case Collector.stop(ref) do
      {%{peak_bytes: peak}, pid} -> max(peak, bytes_now(pid))
      :none -> 0
    end
  end

  @doc """
  What `meter` saw of the process it watched, and the meter's end; nil when
  it watched none. A collection counts once it has ended, so the one a
  process was killed in does not. It waits until every collection has been
  reported, some microseconds, which `stop/1` does not: `metering_us` says
  how long, for the caller to leave out of the step's time.
  """
  @spec finish(meter()) :: reading() | nil
  def finish(nil), do: nil

  def finish({ref, _owner}) do
    started = System.monotonic_time(:microsecond)

    case Collector.finish(ref) do
      {seen, pid} ->
        peak = max(seen.peak_bytes, bytes_now(pid))
        us = System.monotonic_time(:microsecond) - started
        Map.merge(seen, %{peak_bytes: peak, metering_us: us})

      :none ->
        nil
    end
  end

  @doc "Has the steps the calling process runs metered, or not (`measuring?/0`)."
  @spec measure(boolean()) :: :ok
  def measure(true) do
    :erlang.put(@measure_key, true)
    :ok
  end

  def measure(false) do
    :erlang.erase(@measure_key)
    :ok
  end

  @doc "Whether the step the calling process runs is to be metered whatever it takes in."
  @spec measuring?() :: boolean()
  def measuring?, do: :erlang.get(@measure_key) == true

  @doc """
  Notes the collections of a reading (nil: nothing) for the step the calling
  process is running, added to those noted before; `take_collections/0`
  reads them.
  """
  @spec note_collections(reading() | collections() | nil) :: :ok
  def note_collections(nil), do: :ok

  def note_collections(
        %{collections: _, full_collections: _, collection_us: _, metering_us: _} = more
      ) do
    more = Map.take(more, [:collections, :full_collections, :collection_us, :metering_us])

    noted =
      case :erlang.get(@collections_key) do
        :undefined -> more
        noted -> Map.merge(noted, more, fn _key, one, other -> one + other end)
      end

    :erlang.put(@collections_key, noted)
    :ok
  end

  @doc "The collections noted since the last `take_collections/0`, cleared; nil when none were."
  @spec take_collections() :: collections() | nil
  def take_collections do
    case :erlang.erase(@collections_key) do
      :undefined -> nil
      noted -> noted
    end
  end

  @doc """
  Notes a peak of `peak_bytes` under a limit of `limit_bytes` (nil: none)
  for the step the calling process is running; `take/0` reads it.
  """
  @spec note(non_neg_integer(), pos_integer() | nil) :: :ok
  def note(peak_bytes, limit_bytes) when is_integer(peak_bytes) and peak_bytes > 0 do
    case :erlang.get(@key) do
      %{peak_bytes: noted} when noted >= peak_bytes ->
        :ok

      _none_or_lower ->
        :erlang.put(@key, %{peak_bytes: peak_bytes, limit_bytes: limit_bytes})
        :ok
    end
  end

  def note(_peak_bytes, _limit_bytes), do: :ok

  @doc "Notes what `take/0` returned elsewhere (nil: nothing)."
  @spec note(noted() | nil) :: :ok
  def note(%{peak_bytes: peak, limit_bytes: limit}), do: note(peak, limit)
  def note(nil), do: :ok

  @doc "The peak noted since the last `take/0`, cleared; nil when none was."
  @spec take() :: noted() | nil
  def take do
    case :erlang.erase(@key) do
      :undefined -> nil
      noted -> noted
    end
  end

  # The process's size now, in bytes, when it is still there: one that
  # never collected garbage reports nothing to the trace.
  defp bytes_now(pid) do
    case Process.info(pid, [:total_heap_size, :binary]) do
      [total_heap_size: words, binary: binaries] ->
        words * :erlang.system_info(:wordsize) +
          Enum.reduce(binaries, 0, fn {_id, size, _refs}, sum -> sum + size end)

      nil ->
        0
    end
  end
end
