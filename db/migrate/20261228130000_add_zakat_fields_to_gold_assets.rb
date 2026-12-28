class AddZakatFieldsToGoldAssets < ActiveRecord::Migration[8.1]
  def change
    add_column :gold_assets, :zakat_exempt, :boolean, default: false, null: false
    add_column :gold_assets, :hawl_start_date, :date
  end
end
