defmodule Algora.Repo.Migrations.CreateBoneReceipts do
  use Ecto.Migration

  # One row: the date of the last state received from Jarvis.
  def change do
    create table(:bone_receipts, primary_key: false) do
      add :id, :string, primary_key: true
      add :sent_at, :utc_datetime_usec, null: false
    end
  end
end
