defmodule Alternera.Plugin.Provisional.HeapPeakCollectionsTest do
  @moduledoc """
  A meter counts the garbage collections of its process, the full ones
  among them, and their time; the counts travel to the runner beside the
  peak.
  """
  use ExUnit.Case, async: true

  alias Alternera.Plugin.Location
  alias Alternera.Plugin.Provisional.HeapPeak

  # `fun` in a process with room enough to collect only when it is told to,
  # so its collections can be counted exactly.
  defp roomy(fun) do
    parent = self()
    ref = make_ref()
    run = fn -> send(parent, {ref, fun.()}) end
    {_pid, monitor} = :erlang.spawn_opt(run, [:monitor, min_heap_size: 50_000])

    receive do
      {^ref, result} ->
        Process.demonitor(monitor, [:flush])
        result

      {:DOWN, ^monitor, :process, _pid, reason} ->
        flunk("the metered process ended: #{inspect(reason)}")
    end
  end

  test "the collections of the process are counted, the full ones and their time too" do
    reading =
      roomy(fn ->
        meter = HeapPeak.start()
        HeapPeak.watch(meter, self())
        for _ <- 1..3, do: :erlang.garbage_collect(self(), type: :major)
        for _ <- 1..2, do: :erlang.garbage_collect(self(), type: :minor)
        HeapPeak.finish(meter)
      end)

    assert reading.full_collections == 3
    assert reading.collections == 5
    assert is_integer(reading.collection_us) and reading.collection_us >= 0
    assert reading.peak_bytes > 0
  end

  test "a minor collection that goes on as a full one is one collection" do
    parent = self()

    # Traced a second time here, for the raw events.
    spawn_link(fn ->
      session = :trace.session_create(:heap_peak_test, parent, [])
      meter = HeapPeak.start()
      HeapPeak.watch(meter, self())
      :trace.process(session, self(), true, [:garbage_collection])
      kept = Enum.reduce(1..300_000, [], &[{&1, [&1]} | &2])
      :trace.process(session, self(), false, [:garbage_collection])
      reading = HeapPeak.finish(meter)
      send(parent, {:metered, reading, length(kept)})
      Process.sleep(:infinity)
    end)

    assert_receive {:metered, reading, 300_000}, 5_000
    events = trace_events([])
    ends = Enum.count(events, &(&1 in [:gc_minor_end, :gc_major_end]))

    straight_on =
      Enum.count(Enum.chunk_every(events, 2, 1), &(&1 == [:gc_minor_end, :gc_major_start]))

    assert straight_on > 2
    assert reading.collections < ends
    assert reading.collections >= ends - straight_on
    assert reading.full_collections > 2
  end

  defp trace_events(events) do
    receive do
      {:trace, _pid, event, _info} -> trace_events([event | events])
    after
      200 -> Enum.reverse(events)
    end
  end

  test "no collection is missing from a reading, however many processes are metered" do
    counts =
      1..400
      |> Task.async_stream(
        fn _ ->
          meter = HeapPeak.start()
          HeapPeak.watch(meter, self())
          for _ <- 1..5, do: :erlang.garbage_collect()
          HeapPeak.finish(meter).full_collections
        end,
        max_concurrency: 8
      )
      |> Enum.map(fn {:ok, count} -> count end)

    assert Enum.all?(counts, &(&1 >= 5))
  end

  test "a process that ended leaves a whole reading, one that was killed what had arrived" do
    read = fn last ->
      meter = HeapPeak.start()

      {pid, monitor} =
        :erlang.spawn_opt(
          fn ->
            HeapPeak.watch(meter, self())
            for _ <- 1..5, do: :erlang.garbage_collect()
            last.(meter)
          end,
          [:monitor, min_heap_size: 50_000]
        )

      assert_receive {:DOWN, ^monitor, :process, ^pid, _reason}, 1_000
      HeapPeak.finish(meter)
    end

    for _ <- 1..50 do
      assert %{full_collections: 5} = read.(&HeapPeak.done/1)
      assert %{full_collections: seen} = read.(fn _meter -> Process.exit(self(), :kill) end)
      assert seen in 0..5
    end
  end

  test "the time is that of the collections, within the work's own" do
    meter = HeapPeak.start()
    HeapPeak.watch(meter, self())
    started = System.monotonic_time(:microsecond)
    kept = Enum.map(1..500_000, &{&1, &1})
    elapsed = System.monotonic_time(:microsecond) - started
    reading = HeapPeak.finish(meter)

    assert length(kept) == 500_000
    assert reading.collections > 3
    assert reading.collection_us > 0
    assert reading.collection_us <= elapsed + 1_000
  end

  test "two meters of one process each count from their own start" do
    {inner, outer} =
      roomy(fn ->
        outer = HeapPeak.start()
        HeapPeak.watch(outer, self())
        :erlang.garbage_collect()
        inner = HeapPeak.start()
        HeapPeak.watch(inner, self())
        :erlang.garbage_collect()
        inner = HeapPeak.finish(inner)
        :erlang.garbage_collect()
        {inner, HeapPeak.finish(outer)}
      end)

    assert inner.full_collections == 1
    assert outer.full_collections == 3
  end

  test "a meter that watched nothing, or was not started, has no reading" do
    assert HeapPeak.finish(HeapPeak.start()) == nil
    assert HeapPeak.finish(nil) == nil
    assert HeapPeak.stop(HeapPeak.start()) == 0
  end

  test "noted collections add up, and are taken once" do
    assert HeapPeak.take_collections() == nil
    HeapPeak.note_collections(nil)
    assert HeapPeak.take_collections() == nil

    one = %{peak_bytes: 9, collections: 3, full_collections: 1, collection_us: 40, metering_us: 7}
    HeapPeak.note_collections(one)

    HeapPeak.note_collections(%{
      collections: 2,
      full_collections: 0,
      collection_us: 5,
      metering_us: 1
    })

    assert HeapPeak.take_collections() ==
             %{collections: 5, full_collections: 1, collection_us: 45, metering_us: 8}

    assert HeapPeak.take_collections() == nil
  end

  describe "work on a body in a process of its own (`Location.held/4`)" do
    setup do
      HeapPeak.take()
      HeapPeak.take_collections()
      on_exit(fn -> HeapPeak.measure(false) end)
    end

    defp held(fun), do: Location.held(1_000_000, :request_body, Location.empty_view(), fun)
    defp grow, do: length(Enum.map(1..500_000, &{&1, &1}))

    test "its collections are the step's where the host measures" do
      HeapPeak.measure(true)
      assert held(&grow/0) == {:ok, 500_000}
      assert %{peak_bytes: peak} = HeapPeak.take()
      assert peak > 1_000_000
      assert %{collections: count, collection_us: us} = HeapPeak.take_collections()
      assert count > 0 and us > 0
    end

    test "only its peak where the host does not" do
      assert held(&grow/0) == {:ok, 500_000}
      assert %{peak_bytes: _} = HeapPeak.take()
      assert HeapPeak.take_collections() == nil
    end
  end

  test "a host says a step is to be metered" do
    refute HeapPeak.measuring?()
    HeapPeak.measure(true)
    assert HeapPeak.measuring?()
    HeapPeak.measure(false)
    refute HeapPeak.measuring?()
  end
end
