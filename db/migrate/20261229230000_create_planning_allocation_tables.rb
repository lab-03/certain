class CreatePlanningAllocationTables < ActiveRecord::Migration[8.1]
  def change
    create_table :payday_buckets, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.string :name, null: false
      t.decimal :percent, precision: 7, scale: 4, null: false
      t.integer :position, null: false, default: 0
      t.references :destination_account, foreign_key: { to_table: :accounts, on_delete: :nullify }, type: :uuid
      t.timestamps
    end

    add_index :payday_buckets, [ :family_id, :position ]
    add_check_constraint :payday_buckets, "percent > 0 AND percent <= 100", name: "chk_payday_buckets_percent"
    add_check_constraint :payday_buckets, "position >= 0", name: "chk_payday_buckets_position"

    create_table :payday_checklist_items, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.references :payday_bucket, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.string :source_key, null: false
      t.boolean :completed, null: false, default: false
      t.timestamps
    end

    add_index :payday_checklist_items, [ :family_id, :source_key, :payday_bucket_id ], unique: true, name: "idx_payday_checklist_items_unique_source"

    create_table :allocation_buckets, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.string :name, null: false
      t.decimal :target_percent, precision: 7, scale: 4, null: false
      t.integer :position, null: false, default: 0
      t.timestamps
    end

    add_index :allocation_buckets, [ :family_id, :position ]
    add_check_constraint :allocation_buckets, "target_percent > 0 AND target_percent <= 100", name: "chk_allocation_buckets_target_percent"
    add_check_constraint :allocation_buckets, "position >= 0", name: "chk_allocation_buckets_position"

    create_table :allocation_mappings, id: :uuid do |t|
      t.references :allocation_bucket, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.references :account, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.references :security, foreign_key: { on_delete: :cascade }, type: :uuid
      t.timestamps
    end

    add_index :allocation_mappings, [ :account_id, :security_id ], unique: true, where: "security_id IS NOT NULL", name: "idx_allocation_mappings_account_security"
    add_index :allocation_mappings, :account_id, unique: true, where: "security_id IS NULL", name: "idx_allocation_mappings_whole_account"

    create_table :windfall_plans, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid, index: { unique: true }
      t.decimal :discretionary_percent, precision: 7, scale: 4, null: false, default: 20
      t.decimal :goal_percent, precision: 7, scale: 4, null: false, default: 30
      t.decimal :investments_percent, precision: 7, scale: 4, null: false, default: 50
      t.references :goal, foreign_key: { on_delete: :nullify }, type: :uuid
      t.timestamps
    end

    add_check_constraint :windfall_plans, "discretionary_percent >= 0 AND discretionary_percent <= 100", name: "chk_windfall_plans_discretionary"
    add_check_constraint :windfall_plans, "goal_percent >= 0 AND goal_percent <= 100", name: "chk_windfall_plans_goal"
    add_check_constraint :windfall_plans, "investments_percent >= 0 AND investments_percent <= 100", name: "chk_windfall_plans_investments"
  end
end
