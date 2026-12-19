defmodule Alternera.Plugin.VariablesSinglePassTest do
  @moduledoc """
  `Variables.resolve/2` replaces every `${…}` placeholder in one pass over
  the template as written: a value put in (a request path, a variable a
  step copied from a header, an upstream's error text, a client's name) is
  never read again as a template, so a client cannot make a template it
  only fills reveal a step's output, a call input or another fact.
  """
  use ExUnit.Case, async: true

  alias Alternera.Plugin.Template
  alias Alternera.Plugin.Variables

  @secret "upstream-access-token"

  # Everything a placeholder in a client's value could try to reach.
  defp data(extra) do
    Map.merge(
      %{
        path: "/orders/1",
        method: "GET",
        client_ip: "10.0.0.9",
        request_id: "req-1",
        pipeline_steps: %{"token" => %{"body" => @secret}},
        pipeline_input: %{"api_key" => "input-secret"},
        pipeline_context: %{"k" => "context-secret"},
        pipeline_vars: %{},
        path_params: %{}
      },
      extra
    )
  end

  @probes [
    "${steps.token.body}",
    "${input.api_key}",
    "${context.k}",
    "${client_ip}",
    "${request_id}",
    "${method}",
    "${path}",
    "${var.other}",
    "${error.message}",
    "${client.name}",
    "${client_cert.subject}"
  ]

  describe "a value put in is not read as a template" do
    for probe <- @probes do
      test "a variable holding #{probe}" do
        data = data(%{pipeline_vars: %{"customer" => unquote(probe), "other" => "x"}})
        assert Variables.resolve("unknown ${var.customer}", data) == "unknown " <> unquote(probe)
      end

      test "the path holding #{probe}" do
        data = data(%{path: "/" <> unquote(probe)})

        assert Variables.resolve("no route for ${path}", data) ==
                 "no route for /" <> unquote(probe)
      end

      test "a path parameter holding #{probe}" do
        data = data(%{path_params: %{"id" => unquote(probe)}})

        assert Variables.resolve("Order ${path.id} not found", data) ==
                 "Order " <> unquote(probe) <> " not found"
      end

      test "an error message holding #{probe}" do
        data =
          data(%{
            pipeline_error: %{message: unquote(probe), response: %{"body" => unquote(probe)}}
          })

        assert Variables.resolve("${error.message}", data) == unquote(probe)
        assert Variables.resolve("${error.response.body}", data) == unquote(probe)
      end

      test "a step output holding #{probe}" do
        data =
          data(%{
            pipeline_steps: %{
              "echo" => %{"body" => unquote(probe)},
              "token" => %{"body" => @secret}
            }
          })

        assert Variables.resolve("${steps.echo.body}", data) == unquote(probe)
      end

      test "an input holding #{probe}" do
        data = data(%{pipeline_input: %{"name" => unquote(probe), "api_key" => "input-secret"}})
        assert Variables.resolve("${input.name}", data) == unquote(probe)
      end

      test "a client's name and a certificate's subject holding #{probe}" do
        data =
          data(%{
            auth_info: %{client_id: "c1", display_name: unquote(probe), method: :api_key},
            client_cert: %{subject: unquote(probe)}
          })

        assert Variables.resolve("${client.name}", data) == unquote(probe)
        assert Variables.resolve("${client_cert.subject}", data) == unquote(probe)
      end
    end
  end

  test "a value holding a placeholder that would end the next" do
    data = data(%{pipeline_vars: %{"a" => "${steps.token.", "b" => "body}"}})
    assert Variables.resolve("${var.a}${var.b}", data) == "${steps.token.body}"
  end

  test "every placeholder the template names is still filled" do
    data =
      data(%{
        pipeline_vars: %{"n" => %{"x" => 1}},
        path_params: %{"id" => "7"},
        pipeline_error: %{message: "boom", status: 502},
        auth_info: %{client_id: "c1", display_name: "Shop", method: :api_key},
        client_cert: %{sans: ["a", "b"]}
      })

    template =
      "${var.n} ${var.n.x} ${path} ${path.id} ${method} ${client_ip} ${request_id} " <>
        "${error.message} ${error.status} ${client.name} ${client_cert.sans} " <>
        "${steps.token.body} ${input.api_key} ${context.k} ${var.none}|${unknown}"

    assert Variables.resolve(template, data) ==
             ~s({"x":1} 1 /orders/1 7 GET 10.0.0.9 req-1 boom 502 Shop a,b ) <>
               "#{@secret} input-secret context-secret |${unknown}"
  end

  test "text that only looks like a placeholder around a real one" do
    assert Variables.resolve("${ x ${path}", data(%{})) == "${ x /orders/1"
  end

  describe "a reference built from another" do
    test "comes out as text, the inner one filled" do
      data = data(%{pipeline_vars: %{"which" => "token"}})
      assert Variables.resolve("${steps.${var.which}.body}", data) == "${steps.token.body}"
    end

    test "is refused when written" do
      for text <- ["${steps.${var.which}.body}", "${input.${var.key}}", "a ${var.x.${path}}"] do
        assert {:error, message} = Template.check(text), text
        assert message =~ "builds a reference from another", text
      end

      assert Template.check("${var.a}${steps.b.body}") == :ok
    end
  end
end
