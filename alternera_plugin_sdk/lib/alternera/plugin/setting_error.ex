defmodule Alternera.Plugin.SettingError do
  @moduledoc """
  One thing wrong with a step's settings, where it is: what
  `Alternera.Plugin.Settings.cast/3` and a plugin's `settings_opts/1`
  answer, so an editor shows it at its field without reading its text.

    * `key` — the path to the value in the settings, as stored:
      `["calls"]`, `["values", 1, "from"]` (a list's row counted from 0),
      `[]` for the settings as a whole. A rule's error is at the first key
      the rule names.
    * `role` — the field's role (`:location`, `:target`, `:template`,
      `:targets`), or nil.
    * `rule` — what was broken: `:object`, `:unknown`, `:required`, `:type`,
      `:enum`, `:range`, `:length`, `:pattern`, `:bytes`, `:null`, `:items`,
      `:direction`, `:location`, `:variant`, `:targets` (the schema's own
      checks), `:one_of`, `:at_most_one`, `:at_least_one`, `:together`,
      `:requires`, `:only_when` (its rules), or `:plugin` (a plugin's own
      check in `settings_opts/1`).
    * `message` — the words, naming the field within its object
      (`"calls must be a whole number from 1 to 10000"`), without the row
      it is in.

  `Alternera.Plugin.Settings.message/2` renders it as `init/1` has always
  worded its errors, with the row in front (`"Set value 2: from …"`,
  `Plugin.RowError`).
  """

  @enforce_keys [:key, :message]
  defstruct key: [], role: nil, rule: nil, message: nil

  @type path :: [String.t() | non_neg_integer()]

  @type t :: %__MODULE__{
          key: path(),
          role: :location | :target | :template | :targets | nil,
          rule: atom() | nil,
          message: String.t()
        }

  @doc "An error at `key` with `message`, for a plugin's own check (`rule: :plugin`)."
  @spec new(path(), String.t(), keyword()) :: t()
  def new(key, message, opts \\ []) when is_list(key) and is_binary(message) do
    %__MODULE__{
      key: key,
      message: message,
      role: Keyword.get(opts, :role),
      rule: Keyword.get(opts, :rule, :plugin)
    }
  end

  @doc """
  The row of the list `list_key` (a top-level key) the error is in, counted
  from 0, or nil.
  """
  @spec row(t(), String.t()) :: non_neg_integer() | nil
  def row(%__MODULE__{key: [list_key, index | _]}, list_key) when is_integer(index), do: index
  def row(%__MODULE__{}, _list_key), do: nil

  @doc "Whether the error is at `path` or inside it."
  @spec at?(t(), path()) :: boolean()
  def at?(%__MODULE__{key: key}, path), do: List.starts_with?(key, path)
end
