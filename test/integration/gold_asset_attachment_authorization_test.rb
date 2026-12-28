require "test_helper"

class GoldAssetAttachmentAuthorizationTest < ActionDispatch::IntegrationTest
  setup do
    @user_a = users(:family_admin)
    @user_b = users(:empty)
    @unshared_member = users(:family_member)
    @gold_asset = GoldAsset.create!(
      subtype: "coin",
      karat: "gold_pound",
      coin_quantity: 1,
      purchase_price_per_gram: 40000
    )
    @account = families(:dylan_family).accounts.create!(
      name: "Protected gold",
      accountable: @gold_asset,
      balance: 42000,
      currency: "EGP",
      owner: @user_a
    )
    @gold_asset.attachments.attach(
      io: StringIO.new("%PDF-1.4 gold invoice"),
      filename: "invoice.pdf",
      content_type: "application/pdf"
    )
    @attachment = @gold_asset.attachments.first
    @gold_asset.attachments.attach(
      io: File.open(Rails.root.join("test/fixtures/files/square-placeholder.png")),
      filename: "photo.png",
      content_type: "image/png"
    )
    @photo = @gold_asset.attachments.find { |attachment| attachment.filename.to_s == "photo.png" }
  end

  test "same family can access gold asset attachments" do
    sign_in @user_a

    get rails_blob_path(@attachment)
    assert_response :redirect
  end

  test "another family cannot access gold asset attachments" do
    sign_in @user_b

    get rails_blob_path(@attachment)
    assert_response :not_found
  end

  test "unauthenticated user is redirected before gold attachment access" do
    get rails_blob_path(@attachment)

    assert_redirected_to new_session_url
  end

  test "unshared same-family member cannot access gold asset attachments" do
    sign_in @unshared_member

    get rails_blob_path(@attachment)
    assert_response :not_found
  end

  test "same family can access gold attachment thumbnails" do
    variant = @photo.variant(:thumbnail).processed
    sign_in @user_a

    get rails_representation_path(variant)
    assert_response :redirect
  end

  test "another family cannot access gold attachment thumbnails" do
    variant = @photo.variant(:thumbnail).processed
    sign_in @user_b

    get rails_representation_path(variant)
    assert_response :not_found
  end

  test "unshared same-family member cannot access gold attachment thumbnails" do
    variant = @photo.variant(:thumbnail).processed
    sign_in @unshared_member

    get rails_representation_path(variant)
    assert_response :not_found
  end
end
