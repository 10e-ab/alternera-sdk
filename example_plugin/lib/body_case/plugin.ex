defmodule BodyCase.Plugin do
  @moduledoc """
  A step that turns its side's body to upper or lower case: the smallest
  plugin that reads a body, writes it back and brings a step editor.

  The settings are what the step editor writes and the pipeline stores:

      %{"direction" => "response", "case" => "upper"}
  """

  use Alternera.Plugin,
    sdk: 1,
    id: "body_case",
    name: "Body case",
    description: "Turns the body to upper or lower case.",
    directional: true

  require Logger

  alias Alternera.Plugin.Inputs
  alias Alternera.Plugin.Location

  @directions %{"request" => :request, "response" => :response}
  @cases %{"upper" => :upper, "lower" => :lower}

  # Settings are checked once, when the step is prepared; `call/3` gets the
  # options this returns.
  @impl Alternera.Plugin
  def init(%{"direction" => direction} = settings) when is_map_key(@directions, direction) do
    case Map.fetch(@cases, Map.get(settings, "case", "upper")) do
      {:ok, mode} -> {:ok, %{direction: @directions[direction], case: mode}}
      :error -> {:error, ["case must be upper or lower"]}
    end
  end

  def init(_settings), do: {:error, ["direction must be request or response"]}

  # The step reads and writes its side's own body: the signature says so,
  # which puts the step in that side's body phase.
  @impl Alternera.Plugin
  def signature(_settings, derived) do
    own = %{location: own_body(derived.direction), at: []}
    %{derived | reads: derived.reads ++ [own], writes: derived.writes ++ [own]}
  end

  # A step answers with the writes it wants and a summary the proxy records
  # with the execution; the runner applies the writes.
  @impl Alternera.Plugin
  def call(inputs, opts, _context) do
    own = own_body(opts.direction)

    case Inputs.read(inputs, own) do
      {:ok, body} when is_binary(body) ->
        {:ok, [{own, change(body, opts.case)}], %{case: opts.case, bytes: byte_size(body)}}

      {:ok, other} ->
        {:skip, "the body is not text: #{inspect(other, limit: 3)}"}

      {:error, reason} ->
        Logger.error("BodyCase could not read the body: #{reason}")
        {:error, "body_unreadable", "the body could not be read: #{reason}"}
    end
  end

  @impl Alternera.Plugin
  def editor, do: BodyCase.Editor

  # One line for the step's card in the pipeline editor.
  @impl Alternera.Plugin
  def describe(%{"case" => "lower"}), do: "Lower-cases the body"
  def describe(_settings), do: "Upper-cases the body"

  defp change(body, :upper), do: String.upcase(body)
  defp change(body, :lower), do: String.downcase(body)

  defp own_body(direction),
    do: %{in: Location.own_body(Location.phase_side(direction || :request)), path: nil}
end
