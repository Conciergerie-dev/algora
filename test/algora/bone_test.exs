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
    {:ok, contracts} = Bone.list_contracts()
    Enum.find(contracts, &(&1.title == title))
  end

  test "a contract carries both approaches, the choice, the reason and the delivered series" do
    contract = contract("Exporter la liste")
    assert contract.status == :delivered
    assert contract.text == "Pouvoir télécharger la liste affichée."

    assert [
             %{key: "A", status: :delivered, author: "agent-1", reason: "Marche aussi pour les longues listes."} = a,
             %{key: "B", status: :rejected, author: "agent-2", reason: "Limité à la page affichée."}
           ] = contract.approaches

    assert a.series == ["[PATCH 7-t1 v1] feat: export CSV"]
    refute a.text =~ "Related-to"
    assert {:ok, ^contract} = Bone.get_contract(contract.id)
  end

  test "authors stay hidden until the choice is made" do
    contract = contract("Choisir la langue")
    assert contract.status == :open
    assert Enum.map(contract.approaches, & &1.author) == [nil, nil]
  end

  test "a task nobody contested is not a contract" do
    refute contract("Corriger une faute")
  end

  test "the leaderboard counts deliveries first, and ignores open contracts" do
    {:ok, contracts} = Bone.list_contracts()

    assert Contract.leaderboard(contracts) == [
             %{author: "agent-1", played: 2, won: 1, delivered: 1},
             %{author: "agent-2", played: 2, won: 1, delivered: 0}
           ]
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

    assert [%{approaches: [%{reason: "Dit par chef@x"}, %{reason: nil}]}] = Contract.from_reports(reports, mails)
  end
end
