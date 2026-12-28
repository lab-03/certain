require "test_helper"

class GoldAssetAttachmentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @gold_asset = GoldAsset.create!(
      subtype: "bar",
      karat: "24k",
      weight_grams: 5,
      purchase_price_per_gram: 5000
    )
    @account = families(:dylan_family).accounts.create!(
      name: "Gold with invoice",
      accountable: @gold_asset,
      balance: 30000,
      currency: "EGP",
      owner: @user
    )
  end

  test "uploads and appends attachments" do
    file = fixture_file_upload("profile_image.png", "image/png")

    assert_difference "@gold_asset.attachments.count", 1 do
      post gold_asset_attachments_path(@account), params: { attachments: [ file ] }
    end

    second = fixture_file_upload("square-placeholder.png", "image/png")
    assert_difference "@gold_asset.attachments.count", 1 do
      post gold_asset_attachments_path(@account), params: { attachments: [ second ] }
    end

    assert_equal 2, @gold_asset.attachments.count
  end

  test "rejects unsupported mime types using Marcel detection" do
    file = fixture_file_upload("test.txt", "text/plain")

    assert_no_difference "@gold_asset.attachments.count" do
      post gold_asset_attachments_path(@account), params: { attachments: [ file ] }
    end
  end

  test "destroys an attachment" do
    @gold_asset.attachments.attach(
      io: StringIO.new("%PDF-1.4 gold invoice"),
      filename: "invoice.pdf",
      content_type: "application/pdf"
    )
    attachment = @gold_asset.attachments.first

    assert_difference "@gold_asset.attachments.count", -1 do
      delete gold_asset_attachment_path(@account, attachment)
    end
  end

  test "another family cannot destroy a gold attachment" do
    @gold_asset.attachments.attach(
      io: StringIO.new("%PDF-1.4 gold invoice"),
      filename: "invoice.pdf",
      content_type: "application/pdf"
    )
    attachment = @gold_asset.attachments.first
    sign_in users(:empty)

    assert_no_difference "@gold_asset.attachments.count" do
      delete gold_asset_attachment_path(@account, attachment)
    end

    assert_response :not_found
  end
end
