class GoldAsset::AttachmentUpload
  MAX_UPLOAD_PARTS = 2 * GoldAsset::MAX_ATTACHMENTS

  Invalid = Class.new(StandardError)
  InvalidFile = Class.new(Invalid)
  Upload = Data.define(:file, :content_type, :digest)

  def initialize(gold_asset)
    @gold_asset = gold_asset
  end

  def call(files)
    files = Array.wrap(files).compact_blank
    raise Invalid, I18n.t("gold_assets.attachments.no_files_selected") if files.empty?
    raise Invalid, I18n.t("gold_assets.attachments.too_many_parts", count: MAX_UPLOAD_PARTS) if files.size > MAX_UPLOAD_PARTS

    uploads = files.map.with_index(1) { |file, index| prepare(file, index) }

    @gold_asset.with_lock do
      existing_count = @gold_asset.attachments.count
      check_count!(existing_count + uploads.size)
      # `attach` appends; assigning `attachments=` would replace the set.
      @gold_asset.attachments.attach(uploads.map { |upload| blob_for(upload) })
      @gold_asset.save!
    end

    @gold_asset.attachments_attachments.order(:created_at, :id).last(uploads.size)
  end

  private
    def check_count!(count)
      return if count <= GoldAsset::MAX_ATTACHMENTS

      raise Invalid, I18n.t("gold_assets.attachments.cannot_exceed", count: GoldAsset::MAX_ATTACHMENTS)
    end

    def prepare(file, index)
      unless file.is_a?(ActionDispatch::Http::UploadedFile)
        raise Invalid, I18n.t("gold_assets.attachments.no_files_selected")
      end

      invalid_file!(:empty_file, index:) if file.size.zero?
      if file.size > GoldAsset::MAX_ATTACHMENT_SIZE
        invalid_file!(:too_large, index:, max_mb: GoldAsset::MAX_ATTACHMENT_SIZE / 1.megabyte)
      end

      content_type = Marcel::MimeType.for(file.tempfile)
      unless GoldAsset::ALLOWED_CONTENT_TYPES.include?(content_type)
        invalid_file!(:invalid_format, index:, file_format: content_type)
      end

      Upload.new(file, content_type, Digest::SHA256.file(file.path).hexdigest)
    end

    def invalid_file!(error, **options)
      raise InvalidFile, @gold_asset.errors.generate_message(:attachments, error, **options)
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
