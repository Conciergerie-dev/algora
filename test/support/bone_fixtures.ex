defmodule Algora.BoneFixtures do
  @moduledoc "The state Jarvis sends, with made-up tasks (`fixtures/bone.json`)."

  def state(changes \\ %{}) do
    "test/support/fixtures/bone.json"
    |> File.read!()
    |> Jason.decode!()
    |> Map.put("sent_at", DateTime.to_iso8601(DateTime.utc_now()))
    |> Map.merge(changes)
  end

  def send_state(changes \\ %{}), do: changes |> state() |> Algora.Bone.receive_state()
end
