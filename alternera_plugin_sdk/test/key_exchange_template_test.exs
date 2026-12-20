defmodule Alternera.Plugin.KeyExchangeTemplateTest do
  @moduledoc """
  `${key_exchange}` and `${upstream_key_exchange}` read the key exchange the
  host put on the request (`:key_exchange`, `:upstream_key_exchange`), in
  the words a `key_exchange` condition compares, and nothing while it is
  not known.
  """
  use ExUnit.Case, async: true

  alias Alternera.Plugin.Template
  alias Alternera.Plugin.Variables

  test "both connections' key exchange" do
    data = %{key_exchange: "post_quantum", upstream_key_exchange: "classical"}

    assert Variables.resolve("client=${key_exchange} upstream=${upstream_key_exchange}", data) ==
             "client=post_quantum upstream=classical"
  end

  test "nothing while a connection's key exchange is not known" do
    assert Variables.resolve("[${key_exchange}][${upstream_key_exchange}]", %{}) == "[][]"

    assert Variables.resolve("[${upstream_key_exchange}]", %{upstream_key_exchange: nil}) ==
             "[]"
  end

  test "request_fact/2 reads them, and request_facts/0 does not list them" do
    assert Variables.request_fact(:key_exchange, %{key_exchange: "tls12"}) == "tls12"
    assert Variables.request_fact(:upstream_key_exchange, %{}) == nil
    assert Variables.request_fact(:key_exchange, nil) == nil
    refute :key_exchange in Variables.request_facts()
  end

  test "a value put in is not read as a template" do
    data = %{key_exchange: "${path}", path: "/secret"}
    assert Variables.resolve("${key_exchange}", data) == "${path}"
  end

  test "Template resolves them from the view's request and check/1 accepts them" do
    view = %{request: %{key_exchange: "none", upstream_key_exchange: "post_quantum"}}

    assert Template.resolve("${key_exchange}/${upstream_key_exchange}", view) ==
             "none/post_quantum"

    assert Template.check("${key_exchange} ${upstream_key_exchange}") == :ok
    assert {:error, _message} = Template.check("${key_exchanges}")
    assert "key_exchange" in Template.vocabulary().facts
  end
end
