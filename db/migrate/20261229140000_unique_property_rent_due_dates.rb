class UniquePropertyRentDueDates < ActiveRecord::Migration[8.1]
  def change
    remove_index :property_rent_dues, name: "idx_on_property_rent_contract_id_due_date_b64976ec01"
    add_index :property_rent_dues, [ :property_rent_contract_id, :due_date ],
              unique: true,
              name: "index_property_rent_dues_on_contract_and_due_date"
  end
end
