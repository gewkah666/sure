class AddExternalIdToAccounts < ActiveRecord::Migration[8.1]
  def change
    add_column :accounts, :external_id, :string

    # Idempotency key for create_other_asset: a client resubmitting the same
    # external_id gets the existing account instead of a duplicate. Scoped to
    # the family so two households may reuse a key without colliding.
    add_index :accounts, [ :family_id, :external_id ],
      unique: true,
      where: "external_id IS NOT NULL",
      name: "index_accounts_on_family_id_and_external_id"
  end
end
