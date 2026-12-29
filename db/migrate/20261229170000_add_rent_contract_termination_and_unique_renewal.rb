class AddRentContractTerminationAndUniqueRenewal < ActiveRecord::Migration[8.1]
  def change
    add_column :property_rent_contracts, :termination_date, :date
    add_index :property_rent_contracts, :renewed_from_id,
              unique: true,
              where: "renewed_from_id IS NOT NULL",
              name: "index_property_rent_contracts_one_renewal"
  end
end
