defmodule Alternera.Plugin.JsonPathSeekTest do
  @moduledoc """
  `JsonPathSeek`: where the array a path of object keys names begins, in a
  body fed in pieces cut anywhere; `:absent` when the path is not there.
  """
  use ExUnit.Case, async: true

  alias Alternera.Plugin.JsonPath
  alias Alternera.Plugin.JsonPathSeek

  doctest JsonPathSeek

  # The offset of the array's `[` in the whole body, fed in two pieces cut
  # at `cut`.
  defp seek(body, path, cut) do
    first = binary_part(body, 0, cut)
    second = binary_part(body, cut, byte_size(body) - cut)

    case JsonPathSeek.feed(JsonPathSeek.new(path), first) do
      {:found, at} ->
        {:found, at}

      :absent ->
        :absent

      {:more, seek} ->
        case JsonPathSeek.feed(seek, second) do
          {:found, at} -> {:found, cut + at}
          {:more, _seek} -> :more
          :absent -> :absent
        end
    end
  end

  defp everywhere(body, path) do
    results = for cut <- 0..byte_size(body), uniq: true, do: seek(body, path, cut)
    assert [result] = results, inspect(results)
    result
  end

  test "finds the array past other keys, strings with brackets and escapes included" do
    body = ~s({"a":"x}\\"[","b":{"customers":[1]},"n":[1,{"c":2}], "customers" : [ {"id":1} ]})
    {:found, at} = everywhere(body, ["customers"])
    assert binary_part(body, at, 3) == "[ {"
  end

  test "follows a deeper path and compares keys decoded" do
    body = ~s({"d\\u0061ta":{"items":[]}})
    {:found, at} = everywhere(body, ["data", "items"])
    assert binary_part(body, at, 2) == "[]"
  end

  test "absent: a missing key, a value on the way that is no object, a target that is no array" do
    assert everywhere(~s({"a":[1]}), ["customers"]) == :absent
    assert everywhere(~s({"data":[{"items":[]}]}), ["data", "items"]) == :absent
    assert everywhere(~s({"customers":{"a":[]}}), ["customers"]) == :absent
    assert everywhere(~s([{"customers":[]}]), ["customers"]) == :absent
    assert everywhere("text", ["customers"]) == :absent
  end

  test "a body that ends before the array is still looking" do
    assert everywhere(~s({"customers"), ["customers"]) == :more
  end

  test "an array that is not the value found, such as a key's own text, is skipped" do
    body = ~s({"[":"[", "\\"customers\\"":[1], "customers":[2]})
    {:found, at} = everywhere(body, ["customers"])
    assert binary_part(body, at, 3) == "[2]"
  end

  test "a key longer than the most it holds ends the search" do
    seek = JsonPathSeek.new(["rows"], max_key_bytes: 8)
    assert {:more, seek} = JsonPathSeek.feed(seek, ~s({"1234))
    assert JsonPathSeek.feed(seek, "56789") == :absent
  end

  describe "keys/1" do
    test "reads JSONPath, jq and plain keys alike" do
      for path <- ["$.rows", "rows", ".rows[]", "$.rows[*]", " $.rows "],
          do: assert(JsonPathSeek.keys(path) == {:ok, ["rows"]})

      for path <- ["$", ".", "", "$[*]"], do: assert(JsonPathSeek.keys(path) == {:ok, []})
    end

    test "refuses an index" do
      assert {:error, "names object keys only" <> _rest} = JsonPathSeek.keys("$.rows[0].items")
    end
  end

  describe "the keys around the array" do
    @path ["data", "items"]

    defp text({:ok, iodata}), do: IO.iodata_to_binary(iodata)

    test "go out as they came when they are returned as they came" do
      {:ok, head} = JsonPathSeek.head_object(~s({"n":1,"data":{"m":2,"items":), @path)
      {:ok, tail} = JsonPathSeek.tail_object(~s(,"x":3},"t":4}), @path)

      assert text(JsonPathSeek.framed(head, @path, :head)) == ~s({"n":1,"data":{"m":2,"items":)
      assert text(JsonPathSeek.framed(tail, @path, :tail)) == ~s(,"x":3},"t":4})
    end

    test "with :drop only the objects on the way go out, and with :root nothing" do
      assert text(JsonPathSeek.framed(:drop, @path, :head)) == ~s({"data":{"items":)
      assert text(JsonPathSeek.framed(:drop, @path, :tail)) == "}}"
      assert text(JsonPathSeek.framed(:drop, @path, :head, "lines")) == ~s({"data":{"lines":)
      assert JsonPathSeek.framed(:drop, @path, :head, :root) == {:ok, []}
      assert JsonPathSeek.framed(:drop, @path, :tail, :root) == {:ok, []}
    end

    test "a result that does not fit is refused, naming the function" do
      object = fn json -> json |> JsonPath.decode() |> elem(1) end

      assert {:error, "head must return an object" <> _} =
               JsonPathSeek.framed([1], @path, :head)

      assert {:error, ~s(head must keep "data" as one object) <> _} =
               JsonPathSeek.framed(object.(~s({"n":1})), @path, :head)

      assert {:error, ~s(tail must not return "items") <> _} =
               JsonPathSeek.framed(object.(~s({"data":{"items":1}})), @path, :tail)

      assert {:error, ~s(head must not return "lines") <> _} =
               JsonPathSeek.framed(object.(~s({"data":{"lines":1}})), @path, :head, "lines")

      assert {:error, ~s(tail must not return "lines") <> _} =
               JsonPathSeek.framed(object.(~s({"data":{"lines":1}})), @path, :tail, "lines")

      assert {:error, "head returns nil" <> _} =
               JsonPathSeek.framed(object.("{}"), @path, :head, :root)
    end

    test "text that does not decode is an error" do
      assert JsonPathSeek.head_object(~s({"n":tru,"data":{"items":), @path) == :error
      assert JsonPathSeek.tail_object(~s(,"x"}}), @path) == :error
      assert JsonPathSeek.tail_object("}} trailing", @path) == :error
    end
  end
end
