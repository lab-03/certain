class PropertyAttachment::Upload
  MAX_UPLOAD_PARTS = 2 * PropertyAttachment::MAX_ATTACHMENTS_PER_RECORD

  Invalid = Class.new(StandardError)
  InvalidFile = Class.new(Invalid)
  Upload = Data.define(:file, :content_type, :digest)

  def initialize(attachable)
    @attachable = attachable
  end

  def call(files, category: "other")
    files = Array.wrap(files).compact_blank
    raise Invalid, I18n.t("property_attachments.no_files_selected") if files.empty?
    raise Invalid, I18n.t("property_attachments.too_many_parts", count: MAX_UPLOAD_PARTS) if files.size > MAX_UPLOAD_PARTS

    category = category.to_s.presence || "other"
    raise Invalid, I18n.t("property_attachments.invalid_category") unless PropertyAttachment::CATEGORIES.include?(category)

    uploads = files.map.with_index(1) { |file, index| prepare(file, index) }

    created = []
    @attachable.with_lock do
      existing_count = @attachable.property_attachments.count
      check_count!(existing_count + uploads.size)
      uploads.each do |upload|
        attachment = @attachable.property_attachments.create!(category: category)
        attachment.file.attach(blob_for(upload))
        attachment.save!
        created << attachment
      end
    end
    created
  end

  private
    def check_count!(count)
      return if count <= PropertyAttachment::MAX_ATTACHMENTS_PER_RECORD

      raise Invalid, I18n.t("property_attachments.cannot_exceed", count: PropertyAttachment::MAX_ATTACHMENTS_PER_RECORD)
    end

    def prepare(file, index)
      unless file.is_a?(ActionDispatch::Http::UploadedFile)
        raise Invalid, I18n.t("property_attachments.no_files_selected")
      end

      invalid_file!(:empty_file, index:) if file.size.zero?
      if file.size > PropertyAttachment::MAX_ATTACHMENT_SIZE
        invalid_file!(:too_large, index:, max_mb: PropertyAttachment::MAX_ATTACHMENT_SIZE / 1.megabyte)
      end

      content_type = Marcel::MimeType.for(file.tempfile)
      unless PropertyAttachment::ALLOWED_CONTENT_TYPES.include?(content_type)
        invalid_file!(:invalid_format, index:, file_format: content_type)
      end

      Upload.new(file, content_type, Digest::SHA256.file(file.path).hexdigest)
    end

    def invalid_file!(error, **options)
      raise InvalidFile, I18n.t("property_attachments.#{error}", **options)
    end

    def blob_for(upload)
      upload.file.rewind
      {
        io: upload.file.tempfile,
        filename: upload.file.original_filename,
        content_type: upload.content_type,
        identify: false,
        metadata: { "sha256" => upload.digest }
      }
    end
end
