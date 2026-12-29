require "test_helper"

class PropertyAttachmentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @account = accounts(:property)
    @property = @account.property
  end

  test "uploads and deletes a categorized property file" do
    file = fixture_file_upload("profile_image.png", "image/png")

    assert_difference "@property.property_attachments.count", 1 do
      post property_attachments_path(@account), params: { attachments: [ file ], category: "deed", attachable_type: "Property" }
    end

    attachment = @property.property_attachments.last
    assert_equal "deed", attachment.category

    assert_difference "@property.property_attachments.count", -1 do
      delete property_attachment_path(@account, attachment)
    end
  end

  test "rejects SVG uploads" do
    file = Tempfile.new([ "icon", ".svg" ])
    file.write("<svg xmlns='http://www.w3.org/2000/svg'></svg>")
    file.rewind
    upload = Rack::Test::UploadedFile.new(file.path, "image/svg+xml")

    assert_no_difference "@property.property_attachments.count" do
      post property_attachments_path(@account), params: { attachments: [ upload ], category: "other", attachable_type: "Property" }
    end
  end

  test "rejects unsupported mime types using Marcel detection" do
    file = fixture_file_upload("test.txt", "text/plain")

    assert_no_difference "@property.property_attachments.count" do
      post property_attachments_path(@account), params: { attachments: [ file ], category: "other", attachable_type: "Property" }
    end
  end

  test "another family cannot destroy a property attachment" do
    attachment = attach_pdf
    sign_in users(:empty)

    assert_no_difference "@property.property_attachments.count" do
      delete property_attachment_path(@account, attachment)
    end
    assert_response :not_found
  end

  test "unshared same-family member cannot destroy a property attachment" do
    attachment = attach_pdf
    sign_in users(:family_member)

    assert_no_difference "@property.property_attachments.count" do
      delete property_attachment_path(@account, attachment)
    end
    assert_response :not_found
  end

  private
    def attach_pdf
      attachment = @property.property_attachments.create!(category: "purchase_contract")
      attachment.file.attach(io: StringIO.new("%PDF-1.4 contract"), filename: "contract.pdf", content_type: "application/pdf")
      attachment
    end
end
