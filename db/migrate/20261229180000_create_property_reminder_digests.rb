class CreatePropertyReminderDigests < ActiveRecord::Migration[8.1]
  def change
    create_table :property_reminder_digests, id: :uuid do |t|
      t.references :user, null: false, type: :uuid, foreign_key: true
      t.date :local_date, null: false
      t.string :path, null: false
      t.jsonb :items, null: false, default: []
      t.timestamps
    end
    add_index :property_reminder_digests, [ :user_id, :local_date ], unique: true

    create_table :property_reminder_dispatches, id: :uuid do |t|
      t.references :user, null: false, type: :uuid, foreign_key: true
      t.references :property_reminder_digest, null: false, type: :uuid, foreign_key: true
      t.string :remindable_type, null: false
      t.uuid :remindable_id, null: false
      t.string :kind, null: false
      t.timestamps
    end
    add_index :property_reminder_dispatches,
      [ :user_id, :remindable_type, :remindable_id, :kind ],
      unique: true, name: "index_property_reminder_dispatches_uniqueness"

    add_reference :push_deliveries, :property_reminder_digest, type: :uuid, foreign_key: true
    add_index :push_deliveries,
      [ :subscription_type, :subscription_id, :property_reminder_digest_id ],
      unique: true, where: "property_reminder_digest_id IS NOT NULL",
      name: "index_push_deliveries_on_channel_reminder_digest"

    remove_check_constraint :push_deliveries, name: "chk_push_deliveries_insight_version"
    add_check_constraint :push_deliveries,
      <<~SQL.squish,
        (
          insight_id IS NULL AND insight_version IS NULL AND property_reminder_digest_id IS NULL
        ) OR (
          insight_id IS NOT NULL AND insight_version IS NOT NULL AND insight_version > 0
          AND property_reminder_digest_id IS NULL
        ) OR (
          insight_id IS NULL AND insight_version IS NULL AND property_reminder_digest_id IS NOT NULL
        )
      SQL
      name: "chk_push_deliveries_insight_version"
  end
end
