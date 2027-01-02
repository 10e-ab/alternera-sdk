defmodule Alternera.Resource.Verifiers.OfflineActions do
  @moduledoc """
  Rule 11: every action in `offline_actions` is in `read_only_actions`, and names the
  resources it reads, as modules. That they are resources of a package the host has is
  checked when they have been compiled, by the contract kit and by the host.
  """

  alias Alternera.Resource.Info
  alias Alternera.Resource.Verifiers

  @doc false
  def check(dsl, _identity) do
    read_only = Info.read_only_actions(dsl)

    problems =
      for {name, resources} <- Info.offline_actions(dsl),
          problem <- [
            name not in read_only && "is not in read_only_actions",
            not modules?(resources) && "needs a list of the resources it reads"
          ],
          problem,
          do: "offline_actions #{inspect(name)} #{problem}"

    if problems == [],
      do: :ok,
      else: {:error, Verifiers.message("11 (offline actions)", Enum.join(problems, "; "))}
  end

  defp modules?([_ | _] = resources),
    do: Enum.all?(resources, &(is_atom(&1) and match?("Elixir." <> _, Atom.to_string(&1))))

  defp modules?(_other), do: false
end
