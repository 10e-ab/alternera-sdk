defmodule Alternera.Plugin.ClientNamingTest do
  @moduledoc """
  The signed-in client in the contract: `${client.<field>}`, `client_ref/2`,
  `Provisional.Identity`, an outbound call's `as: {:client, id}` and a
  source context's `as_client_id`. The names before 0.10.3 (`caller`,
  `proxy_user`) are refused or read as nothing, never taken for the new.
  """
  use ExUnit.Case, async: true

  alias Alternera.Plugin.Provisional.Identity
  alias Alternera.Plugin.Provisional.Outbound
  alias Alternera.Plugin.Template
  alias Alternera.Plugin.Test, as: PluginTest
  alias Alternera.Plugin.Variables

  @id "0192f0c4-0000-7000-8000-000000000001"

  describe "client_ref/2" do
    test "a registered client is client:<id>, whichever credential it used" do
      assert Variables.client_ref(%{client_id: @id, method: :api_key}, "10.0.0.1") ==
               "client:" <> @id

      assert Variables.client_ref(
               %{client_id: @id, method: :jwt, trusted_issuer_id: "i", subject: "s"},
               nil
             ) == "client:" <> @id
    end

    test "a token subject no client claims is subject:<issuer>:<subject>" do
      auth_info = %{method: :jwt, trusted_issuer_id: "issuer-1", subject: "service-a"}
      assert Variables.client_ref(auth_info, "10.0.0.1") == "subject:issuer-1:service-a"
    end

    test "a subject over 500 bytes is named by its digest" do
      subject = String.duplicate("s", 501)
      auth_info = %{method: :jwt, trusted_issuer_id: "issuer-1", subject: subject}
      digest = :sha256 |> :crypto.hash(subject) |> Base.encode16(case: :lower)

      assert Variables.client_ref(auth_info, nil) == "subject:issuer-1:sha256:" <> digest
    end

    test "an anonymous request is its address, text or tuple, or nothing" do
      assert Variables.client_ref(nil, "10.0.0.1") == "address:10.0.0.1"
      assert Variables.client_ref(%{}, {10, 0, 0, 1}) == "address:10.0.0.1"
      assert Variables.client_ref(nil, nil) == nil
    end

    test "an internal replay has none" do
      assert Variables.client_ref(%{method: "internal", client_id: @id}, "10.0.0.1") == nil
    end

    test "the key before 0.10.3 does not name a client" do
      assert Variables.client_ref(%{proxy_user_id: @id}, "10.0.0.1") == "address:10.0.0.1"
    end
  end

  describe "request_fact(:client, …)" do
    test "a registered client's fields, those it lacks left out" do
      request = %{
        auth_info: %{
          client_id: @id,
          display_name: "Billing",
          method: :api_key,
          groups: ["partners", "billing"]
        }
      }

      assert Variables.request_fact(:client, request) == %{
               "id" => @id,
               "name" => "Billing",
               "method" => "api_key",
               "groups" => ["partners", "billing"],
               "ref" => "client:" <> @id
             }
    end

    test "a token subject no client claims has a subject and an issuer, no id" do
      request = %{
        auth_info: %{
          method: :jwt,
          subject: "service-a",
          token_iss: "https://issuer.example",
          trusted_issuer_id: "issuer-1",
          scopes: ["read"]
        }
      }

      client = Variables.request_fact(:client, request)

      assert client["subject"] == "service-a"
      assert client["issuer"] == "https://issuer.example"
      assert client["scopes"] == ["read"]
      assert client["ref"] == "subject:issuer-1:service-a"
      refute Map.has_key?(client, "id")
    end

    test "an anonymous request has no client" do
      assert Variables.request_fact(:client, %{auth_info: nil}) == nil
      assert Variables.request_fact(:client, %{}) == nil
      assert Variables.request_fact(:client, nil) == nil
    end

    test "is one of the request facts" do
      assert :client in Variables.request_facts()
      refute :caller in Variables.request_facts()
    end
  end

  describe "${client.<field>}" do
    setup do
      %{
        data: %{
          auth_info: %{
            client_id: @id,
            display_name: "Billing",
            method: :api_key,
            groups: ["partners", "billing"]
          },
          client_cert: %{"subject" => "CN=billing"}
        }
      }
    end

    test "reads the client's fields, lists joined with a comma", %{data: data} do
      assert Variables.resolve("${client.ref} ${client.name} ${client.groups}", data) ==
               "client:#{@id} Billing partners,billing"
    end

    test "a field the client lacks reads as nothing", %{data: data} do
      assert Variables.resolve("[${client.subject}][${client.key}]", data) == "[][]"
    end

    test "an anonymous request reads as nothing" do
      assert Variables.resolve("[${client.ref}]", %{}) == "[]"
    end

    test "leaves ${client_cert.…} and ${client_ip} to their own facts", %{data: data} do
      data = Map.put(data, :client_ip, "10.0.0.1")

      assert Variables.resolve("${client_cert.subject} ${client_ip} ${client.id}", data) ==
               "CN=billing 10.0.0.1 " <> @id
    end
  end

  describe "Template.check/1" do
    test "takes ${client.<field>}" do
      assert Template.check("${client.ref}") == :ok
      assert "client" in Template.vocabulary().namespaces
      refute "caller" in Template.vocabulary().namespaces
    end

    test "names the reference a ${caller.<field>} meant" do
      assert Template.check("${caller.key}") ==
               {:error, "${caller.key} is not a reference: did you mean ${client.ref}?"}

      assert Template.check("${caller.groups}") ==
               {:error, "${caller.groups} is not a reference: did you mean ${client.groups}?"}
    end
  end

  describe "Provisional.Identity" do
    test "client/3 is anonymous until a test signs one in" do
      assert Identity.client(PluginTest.context(), "https://upstream.example", 60) == :anonymous
    end

    test "client/3 gives the signed-in client's claims, which sign/2 signs" do
      PluginTest.sign_in("client-1")
      context = PluginTest.context()

      assert {:ok, %{"sub" => "client-1"} = claims} =
               Identity.client(context, "https://upstream.example", 60)

      assert {:ok, "test-token." <> text} = Identity.sign(context, claims)
      assert text =~ "sub=client-1"

      PluginTest.sign_in(nil)
      assert Identity.client(context, "https://upstream.example", 60) == :anonymous
    end
  end

  describe "Provisional.Outbound" do
    @request %{method: "GET", url: "https://upstream.example/"}

    test "a call is made as: {:client, id}" do
      test = self()

      PluginTest.stub_outbound(fn _request, _context, opts ->
        send(test, {:opts, opts})
        {:ok, %{status: 200, headers: [], body: ""}}
      end)

      Outbound.call(PluginTest.context(), @request, as: {:client, @id})

      assert_received {:opts, opts}
      assert opts[:as] == {:client, @id}
    end

    test "as: {:proxy_user, id} is refused" do
      assert_raise ArgumentError, ~r/as: \{:client, id\}/, fn ->
        Outbound.call(PluginTest.context(), @request, as: {:proxy_user, @id})
      end
    end
  end

  describe "a source's context" do
    test "names the client its calls are made as" do
      context = PluginTest.source_context(nil)

      assert is_binary(context.as_client_id)
      refute Map.has_key?(context, :proxy_user_id)
    end
  end
end
