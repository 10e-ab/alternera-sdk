defmodule Alternera.Plugin.Editor.RowErrors do
  @moduledoc """
  A step's save errors split by the row of a list they are about, for an
  editor that shows each at its row (`Plugin.RowError` reads the row:
  `To row 2 (…): …`, `input 3: …`, `Set value 1: …`, after at most one
  `<Plugin name>: `). `TargetList` splits its To rows with it, the Set
  editor its values and the Call editor its inputs.
  """

  alias Alternera.Plugin.RowError
  alias Alternera.Plugin.SettingError

  @doc """
  `errors` split by the `label` row they are about: a map of row (from 0,
  below `count`) to the first reason about it, without its `<label> N
  (…):`, passed through `reword` (an editor that draws its rows by names
  of its own says them so) and then capitalised (a later reason about the
  same row is left out), and the other messages, unchanged and in order.
  A message about a row past the last stays among the others, so the
  editor can show it above the list rather than lose it.
  """
  @spec split([term()] | nil, String.t(), non_neg_integer(), (String.t() -> String.t())) ::
          {%{non_neg_integer() => String.t()}, [term()]}
  def split(errors, label, count, reword \\ & &1) do
    {by_row, rest} =
      Enum.reduce(errors || [], {%{}, []}, fn message, {by_row, rest} ->
        case RowError.parse(message, label) do
          {at, reason} when at < count ->
            {Map.put_new_lazy(by_row, at, fn -> capitalize(reword.(reason)) end), rest}

          _other ->
            {by_row, [message | rest]}
        end
      end)

    {by_row, Enum.reverse(rest)}
  end

  @doc """
  `split/4` by key: with `setting_errors` (the `setting_errors` prop, from
  a `settings: :cast` plugin) about the list at `list_key`, each row's
  first error by its key, its text without the field's name in front of a
  colon, capitalised; the others as text, a row's past the last with its
  `label` and number in front. Without any, the messages, as `split/4`
  reads them (a plugin that does not key its errors).
  """
  @spec split_keyed(
          [SettingError.t()] | nil,
          [term()] | nil,
          String.t(),
          String.t(),
          non_neg_integer(),
          (String.t() -> String.t())
        ) :: {%{non_neg_integer() => String.t()}, [String.t()]}
  def split_keyed(setting_errors, errors, list_key, label, count, reword \\ & &1)

  def split_keyed(setting_errors, errors, _list_key, label, count, reword)
      when setting_errors in [nil, []],
      do: split(errors, label, count, reword)

  def split_keyed(setting_errors, _errors, list_key, label, count, reword) do
    {by_row, rest} =
      Enum.reduce(setting_errors, {%{}, []}, fn %SettingError{} = error, {by_row, rest} ->
        case SettingError.row(error, list_key) do
          at when is_integer(at) and at < count ->
            {Map.put_new_lazy(by_row, at, fn -> capitalize(reword.(field_text(error))) end), rest}

          at when is_integer(at) ->
            {by_row, ["#{label} #{at + 1}: #{error.message}" | rest]}

          nil ->
            {by_row, [error.message | rest]}
        end
      end)

    {by_row, Enum.reverse(rest)}
  end

  @doc """
  The first of `setting_errors` at `path` or under it, nil without one:
  where an editor that draws one field asks for its error.
  """
  @spec at([SettingError.t()] | nil, SettingError.path()) :: SettingError.t() | nil
  def at(setting_errors, path), do: Enum.find(setting_errors || [], &SettingError.at?(&1, path))

  @doc """
  An error's words at its field, which names it already: the message
  without its field's name in front of a colon (`"to: a request step
  cannot …"`), capitalised.
  """
  @spec field_text(SettingError.t()) :: String.t()
  def field_text(%SettingError{key: key, message: message}) do
    name = key |> Enum.reverse() |> Enum.find(&is_binary/1)

    text =
      case name && String.split(message, name <> ": ", parts: 2) do
        ["", rest] -> rest
        _other -> message
      end

    capitalize(text)
  end

  @doc "`text` with its first letter in upper case."
  @spec capitalize(String.t()) :: String.t()
  def capitalize(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest
  def capitalize(text), do: text
end
