defmodule Algora.BoneTest do
  use ExUnit.Case, async: true

  alias Algora.Bone.Contract
  alias Algora.BoneFixtures

  defp contract(title) do
    {:ok, contracts} = Contract.from_state(BoneFixtures.state())
    Enum.find(contracts, &(&1.title == title))
  end

  test "a contract carries the quotes, the choice, the reason and its real cost" do
    contract = contract("Exporter la liste")
    assert contract.status == :delivered
    assert contract.text == "Pouvoir télécharger la liste affichée."

    assert [
             %{key: "A", status: :delivered, author: "agent-1", reason: "Marche aussi pour les longues listes."} = a,
             %{key: "B", status: :rejected, author: "agent-2", reason: "Limité à la page affichée.", cost: nil} = b
           ] = contract.approaches

    assert {a.quote, a.cost, b.quote} == {Decimal.new("40"), Decimal.new("31.20"), Decimal.new("25.50")}
    assert Contract.points(a) == Decimal.new("8.80")
    assert Contract.points(b) == nil
  end

  test "a task nobody contested is still a task" do
    assert %{status: :open, approaches: []} = contract("Corriger une faute")
  end

  test "the id comes from the Message-ID, however it is written" do
    ids =
      for id <- ["t1@x.org", " <T1@X.org> "] do
        [first | _] = BoneFixtures.state()["tasks"]
        {:ok, [task]} = Contract.from_state(%{"tasks" => [%{first | "message_id" => id}]})
        task.id
      end

    assert [id, id] = ids
  end
end
