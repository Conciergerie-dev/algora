defmodule Algora.BoneTest do
  # The fixture was produced by the real BONE 0.9.5 from made-up mails.
  use ExUnit.Case, async: false

  alias Algora.Bone
  alias Algora.Bone.Contract

  @fixtures "test/support/fixtures/bone"

  setup do
    configure(exports: ["#{@fixtures}/all.json"], maildir: "#{@fixtures}/maildir")
    on_exit(fn -> Application.delete_env(:algora, Bone) end)
  end

  defp configure(config), do: Application.put_env(:algora, Bone, config)

  defp contract(title) do
    {:ok, contracts, _mails} = Bone.list_contracts()
    Enum.find(contracts, &(&1.title == title))
  end

  test "a contract carries the quotes, the choice, the reason, the delivered series and its real cost" do
    contract = contract("Exporter la liste")
    assert contract.status == :delivered
    assert contract.text == "Pouvoir télécharger la liste affichée."

    assert [
             %{key: "A", status: :delivered, author: "agent-1", reason: "Marche aussi pour les longues listes."} = a,
             %{key: "B", status: :rejected, author: "agent-2", reason: "Limité à la page affichée.", cost: nil} = b
           ] = contract.approaches

    assert a.series == ["[PATCH 7-t1 v1] feat: export CSV"]
    refute a.text =~ ~r/Related-to|Devis/
    assert {a.quote, a.cost, b.quote} == {Decimal.new("40"), Decimal.new("31.20"), Decimal.new("25.50")}
    assert Contract.points(a) == Decimal.new("8.80")
    assert Contract.points(b) == nil
  end

  test "a task nobody contested is still a task" do
    assert %{status: :open, approaches: []} = contract("Corriger une faute")
  end

  test "a mail already read is not read again" do
    {:ok, contracts, mails} = Bone.list_contracts()
    marked = Map.new(mails, fn {file, mail} -> {file, %{mail | name: "déjà lu"}} end)
    {:ok, again, _} = Bone.list_contracts(marked)
    assert length(again) == length(contracts)
    assert again |> Enum.flat_map(& &1.approaches) |> Enum.map(& &1.author) |> Enum.uniq() == ["déjà lu"]
  end

  test "one unreadable export is an error, never a partial list" do
    configure(exports: ["#{@fixtures}/all.json", "nowhere.json"], maildir: "#{@fixtures}/maildir")
    assert Bone.list_contracts() == {:error, :unreadable}

    configure(exports: ["#{@fixtures}/all.json"], maildir: nil)
    assert Bone.list_contracts() == {:error, :unreadable}

    configure([])
    assert Bone.list_contracts() == {:error, :not_configured}
  end

  test "a reason only comes from who made the decision" do
    report = %{
      "type" => "request",
      "subject" => "[TODO 1] X · approche a",
      "message-id" => "<a@x>",
      "acked" => "chef@x",
      "related-to" => [%{"subject" => "[TODO 1] X", "message-id" => "<x@x>"}]
    }

    reports = [
      %{"type" => "request", "subject" => "[TODO 1] X", "message-id" => "<x@x>"},
      report,
      Map.merge(report, %{"subject" => "[TODO 1] X · approche b", "message-id" => "<b@x>"})
    ]

    mails =
      Map.new(["agent@x", "chef@x"], fn address ->
        mail = %Bone.Mail{
          message_id: address,
          in_reply_to: "a@x",
          address: address,
          text: "!Approved.\n\nDit par #{address}"
        }

        {address, mail}
      end)

    assert %{approaches: [%{reason: "Dit par chef@x"}, %{reason: nil}]} =
             reports |> Contract.from_reports(mails) |> Enum.find(&(&1.title == "X"))
  end

  describe "what Jarvis writes in a thread" do
    @request %{"type" => "request", "subject" => "[TODO 1] X", "message-id" => "<x@x>"}
    @approach %{
      "type" => "request",
      "subject" => "[TODO 1] X · approche a",
      "message-id" => "<a@x>",
      "acked" => "chef@x",
      "closed" => "chef@x",
      "close-reason" => "resolved",
      "related-to" => [%{"subject" => "[TODO 1] X", "message-id" => "<x@x>"}]
    }

    defp mail(id, parent, text, session \\ "jarvis", from \\ "chef@x") do
      Bone.Mail.parse(
        "From: \"J\" <#{from}>\r\nMessage-ID: <#{id}>\r\n" <>
          if(parent, do: "In-Reply-To: <#{parent}>\r\n", else: "") <>
          "X-Jarvis-Session: #{session}\r\nX-Jarvis-Fiche: eyJuIjox\r\n fQ==\r\n\r\n" <> text
      )
    end

    defp read(mails) do
      [task] = Contract.from_reports([@request, @approach], Map.new(mails, &{&1.message_id, &1}))
      task
    end

    test "the text is the last description, whatever its place in the mail" do
      task =
        read([
          mail("x@x", nil, "First"),
          mail("1@x", "x@x", "Spec v2\r\n\r\nSecond\r\nSpec v9\r\nstill the text"),
          mail("2@x", "x@x", "!Approved.\r\n\r\na note\r\n\r\nSpec v10\r\n\r\nTenth"),
          mail("3@x", "x@x", "state : IN_REVIEW"),
          mail("4@x", "x@x", "Spec v11\r\n\r\nFrom an agent", "cc-mac-a")
        ])

      assert task.text == "Tenth"

      assert read([mail("x@x", nil, "First"), mail("1@x", "x@x", "Spec v1\r\n\r\nA\r\nSpec v9\r\nB")]).text ==
               "A\nSpec v9\nB"

      assert read([mail("x@x", nil, "First"), mail("1@x", "x@x", "Spec v1")]).text == ""
    end

    test "the real cost and the reason, on an approach closed without its series" do
      assert %{approaches: [approach]} =
               read([
                 mail("a@x", nil, "!Related-to: <x@x>\r\n\r\nDevis: 40.00 $\r\n\r\nThis way."),
                 mail("1@x", "a@x", "!Approved.\r\n\r\nSimpler.\r\n\r\nSpec v1\r\n\r\nThat way."),
                 mail("2@x", "a@x", "!Applied.\r\n\r\nCout: 31.20"),
                 mail("3@x", "a@x", "!Applied.\r\n\r\nCout: 1.00", "cc-mac-a", "agent@x")
               ])

      assert %{reason: "Simpler.", text: "That way.", status: :delivered} = approach
      assert Contract.points(approach) == Decimal.new("8.80")
    end
  end
end
