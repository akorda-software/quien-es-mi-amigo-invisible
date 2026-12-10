defmodule QuienEsMiAmigoInvisible.Repo.Migrations.CreateGroupsTables do
  use Ecto.Migration

  def change do
    create table(:groups, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :creator_user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :text, null: false
      add :mode, :string, null: false
      add :status, :string, null: false, default: "invitando"
      add :budget_enabled, :boolean, null: false, default: false
      add :budget_amount, :decimal
      add :budget_currency, :string, null: false, default: "EUR"
      add :date_enabled, :boolean, null: false, default: false
      add :exchange_date, :date
      add :exchange_place, :text
      add :welcome_message, :text
      add :wishlist_enabled, :boolean, null: false, default: false
      add :drawn_at, :utc_datetime
      add :archived_at, :utc_datetime
      add :reminder_sent_on, :date

      timestamps(type: :utc_datetime)
    end

    create index(:groups, [:creator_user_id])

    create table(:memberships, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :group_id, references(:groups, on_delete: :delete_all, type: :binary_id), null: false
      add :email, :citext, null: false
      add :status, :string, null: false, default: "pendiente"
      add :user_id, references(:users, on_delete: :delete_all)
      add :display_name, :text
      add :wishlist, :text
      add :secret_color, :text
      add :joined_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:memberships, [:group_id, :email])
    create unique_index(:memberships, [:id, :group_id])
    create index(:memberships, [:group_id, :status])
    create index(:memberships, [:user_id])
    create index(:memberships, [:email, :status])

    create table(:exclusions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :group_id, references(:groups, on_delete: :delete_all, type: :binary_id), null: false
      add :giver_membership_id, :binary_id, null: false
      add :receiver_membership_id, :binary_id, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:exclusions, [:group_id, :giver_membership_id, :receiver_membership_id])

    create constraint(:exclusions, :exclusions_no_self,
             check: "giver_membership_id <> receiver_membership_id"
           )

    execute(
      """
      ALTER TABLE exclusions
        ADD CONSTRAINT exclusions_giver_membership_fkey
        FOREIGN KEY (giver_membership_id, group_id)
        REFERENCES memberships (id, group_id)
        ON DELETE CASCADE
      """,
      "ALTER TABLE exclusions DROP CONSTRAINT exclusions_giver_membership_fkey"
    )

    execute(
      """
      ALTER TABLE exclusions
        ADD CONSTRAINT exclusions_receiver_membership_fkey
        FOREIGN KEY (receiver_membership_id, group_id)
        REFERENCES memberships (id, group_id)
        ON DELETE CASCADE
      """,
      "ALTER TABLE exclusions DROP CONSTRAINT exclusions_receiver_membership_fkey"
    )

    create table(:conversations, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :group_id, references(:groups, on_delete: :delete_all, type: :binary_id), null: false
      add :giver_membership_id, :binary_id, null: false
      add :receiver_membership_id, :binary_id, null: false
      add :status, :string, null: false, default: "active"
      add :closed_reason, :string

      timestamps(type: :utc_datetime)
    end

    create index(:conversations, [:group_id])

    create unique_index(:conversations, [:giver_membership_id],
             where: "status = 'active'",
             name: :conversations_one_active_giver
           )

    create unique_index(:conversations, [:receiver_membership_id],
             where: "status = 'active'",
             name: :conversations_one_active_receiver
           )

    create constraint(:conversations, :conversations_no_self,
             check: "giver_membership_id <> receiver_membership_id"
           )

    execute(
      """
      ALTER TABLE conversations
        ADD CONSTRAINT conversations_giver_membership_fkey
        FOREIGN KEY (giver_membership_id, group_id)
        REFERENCES memberships (id, group_id)
        ON DELETE CASCADE
      """,
      "ALTER TABLE conversations DROP CONSTRAINT conversations_giver_membership_fkey"
    )

    execute(
      """
      ALTER TABLE conversations
        ADD CONSTRAINT conversations_receiver_membership_fkey
        FOREIGN KEY (receiver_membership_id, group_id)
        REFERENCES memberships (id, group_id)
        ON DELETE CASCADE
      """,
      "ALTER TABLE conversations DROP CONSTRAINT conversations_receiver_membership_fkey"
    )

    create table(:messages, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :conversation_id, references(:conversations, on_delete: :delete_all, type: :binary_id),
        null: false

      add :role, :string, null: false

      add :sender_membership_id,
          references(:memberships,
            on_delete: {:nilify, [:sender_membership_id]},
            type: :binary_id
          )

      add :body, :text, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:messages, [:conversation_id, :inserted_at])

    create table(:notifications, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :group_id, references(:groups, on_delete: :delete_all, type: :binary_id), null: false

      add :membership_id, references(:memberships, on_delete: :delete_all, type: :binary_id),
        null: false

      add :kind, :string, null: false
      add :dedup_key, :string, null: false
      add :payload, :map, default: %{}
      add :delivered_at, :utc_datetime
      add :attempts, :integer, null: false, default: 0

      timestamps(type: :utc_datetime)
    end

    create unique_index(:notifications, [:dedup_key])
    create index(:notifications, [:group_id, :kind])
    create index(:notifications, [:membership_id])
  end
end
