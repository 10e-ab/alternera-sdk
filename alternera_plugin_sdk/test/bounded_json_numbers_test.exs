defmodule Alternera.Plugin.BoundedJsonNumbersTest do
  @moduledoc """
  A number literal over `JsonPath.max_number_bytes/0` bytes is not JSON to
  any decode of this package: the stdlib decoder would make a bignum of
  it, at about 136 ms of CPU per MiB of digits, and raise past about 1.26
  million digits.
  """
  use ExUnit.Case, async: true

  alias Alternera.Plugin.JsonIndex
  alias Alternera.Plugin.JsonPath
  alias Alternera.Plugin.ValueType

  @max JsonPath.max_number_bytes()

  defp digits(count), do: String.duplicate("7", count)

  describe "JsonPath.decode/1 and decode_plain/1" do
    test "take a number of the most bytes a literal may have" do
      text = ~s({"n": #{digits(@max)}})

      assert {:ok, %Jason.OrderedObject{values: [{"n", n}]}} = JsonPath.decode(text)
      assert n == String.to_integer(digits(@max))
      assert {:ok, %{"n" => ^n}} = JsonPath.decode_plain(text)
    end

    test "refuse a longer integer and name where it stands" do
      text = ~s({"n": #{digits(@max + 1)}})

      for decode <- [&JsonPath.decode/1, &JsonPath.decode_plain/1] do
        assert {:error, %JSON.DecodeError{offset: 6, message: message}} = decode.(text)
        assert message =~ "a number longer than the #{@max} bytes a number may have"
      end
    end

    test "refuse a longer float, a negative one and an exponent form, in the same words" do
      for literal <- ["0." <> digits(@max), "-" <> digits(@max), digits(@max) <> "e3"],
          decode <- [&JsonPath.decode/1, &JsonPath.decode_plain/1] do
        assert {:error, %JSON.DecodeError{offset: 4, message: message}} =
                 decode.("[1, #{literal}]")

        assert message ==
                 "a number longer than the #{@max} bytes a number may have, at position 4"
      end
    end

    test "name the number, not the same digits in a string before it" do
      long = digits(@max + 1)
      text = ~s({"s": "#{long}", "q": "a\\"#{long}", "n": #{long}})

      assert {:error, %JSON.DecodeError{offset: offset}} = JsonPath.decode(text)
      assert binary_part(text, offset - 5, 5) == ~s("n": )
      assert binary_part(text, offset, @max + 1) == long
    end

    test "a float out of range is an invalid number, as before" do
      assert {:error, %JSON.DecodeError{offset: 1, message: message}} = JsonPath.decode("[1e999]")
      assert message =~ "invalid escape or number"
    end

    test "refuse a number of two million digits as an error, not a raise" do
      assert {:error, %JSON.DecodeError{offset: 0}} = JsonPath.decode(digits(2_000_000))
    end

    test "decode numbers as before" do
      assert {:ok, [1, -2, 1.5, 1.0e5, 2.5e-3, 0]} =
               JsonPath.decode("[1, -2, 1.5, 1e5, 2.5E-3, 0]")

      assert {:ok, [1, -2, 1.5, 1.0e5]} = JsonPath.decode_plain("[1, -2, 1.5, 1e5]")
    end

    test "a long run of digits inside a string is text" do
      text = ~s({"s": "#{digits(@max * 3)}"})
      assert {:ok, %{"s" => s}} = JsonPath.decode_plain(text)
      assert byte_size(s) == @max * 3
    end

    test "decode_plain keeps the last of a repeated key, as JSON.decode/1 does" do
      text = ~s({"a": 1, "a": 2})
      assert JsonPath.decode_plain(text) == JSON.decode(text)
    end
  end

  describe "JsonIndex.build/2" do
    test "indexes a text whose numbers are within the bound" do
      assert {:ok, _index} = JsonIndex.build(~s({"n": #{digits(@max)}, "f": 1.5e3}))
    end

    test "refuses the text JsonPath.decode/1 refuses" do
      for text <- [
            ~s({"n": #{digits(@max + 1)}}),
            ~s([0.#{digits(@max)}]),
            "[1e999]",
            "-1.0e999"
          ] do
        assert {:error, _reason} = JsonPath.decode(text)
        assert JsonIndex.build(text) == {:error, :not_json}
      end
    end
  end

  describe ~s(ValueType.convert/2 to "json") do
    test "decodes as before and refuses a number over the bound" do
      assert ValueType.convert(~s({"a": [1, 2.5]}), "json") == {:ok, %{"a" => [1, 2.5]}}
      assert ValueType.convert(digits(@max + 1), "json") == :error
    end
  end
end
