require "test_helper"

class PropertyAttachmentAuthorizationTest < ActionDispatch::IntegrationTest
  setup do
    @user_a = users(:family_admin)
    @user_b = users(:empty)
    @unshared_member = users(:family_member)
    @account = accounts(:property)
    @attachment = @account.property.property_attachments.create!(category: "deed")
    @attachment.file.attach(
      io: StringIO.new("%PDF-1.4 deed"),
      filename: "deed.pdf",
      content_type: "application/pdf"
    )
  end

  test "same family owner can access property attachments" do
    sign_in @user_a
    get rails_blob_path(@attachment.file)
    assert_response :redirect
  end

  test "another family cannot access property attachments" do
    sign_in @user_b
    get rails_blob_path(@attachment.file)
    assert_response :not_found
  end

  test "unshared same-family member cannot access property attachments" do
    sign_in @unshared_member
    get rails_blob_path(@attachment.file)
    assert_response :not_found
  end
end
