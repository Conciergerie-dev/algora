defmodule Algora.Repo.Migrations.CreateBoneChoices do
  use Ecto.Migration

  def change do
    create table(:bone_choices) do
      add :task_message_id, :string, null: false
      add :approach_message_id, :string, null: false
      add :reason, :text, null: false, default: ""

      timestamps()
    end

    create unique_index(:bone_choices, [:task_message_id])
  end
end
