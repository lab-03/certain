class PaydayAllocatorsController < ApplicationController
  before_action :require_non_guest!, only: %i[update checklist]

  def show
    load_allocator
  end

  def update
    @allocator = PaydayAllocator.new(user: Current.user, **allocator_query)
    @allocator.save_buckets!(bucket_rows, accessible_account_ids: accessible_account_ids)
    redirect_to payday_allocator_path(allocator_query), notice: t(".success")
  rescue ActiveRecord::RecordInvalid => error
    @bucket_errors = error.record.errors
    load_allocator
    flash.now[:alert] = t(".failure")
    render :show, status: :unprocessable_entity
  end

  def checklist
    @allocator = PaydayAllocator.new(user: Current.user, **allocator_query)
    @allocator.update_checklist!(params[:source_key], params[:completed_bucket_ids])
    redirect_to payday_allocator_path(allocator_query), notice: t(".success")
  rescue ArgumentError
    load_allocator
    flash.now[:alert] = t(".failure")
    render :show, status: :unprocessable_entity
  end

  private
    def load_allocator
      @as_of = Date.current
      @allocator ||= PaydayAllocator.new(user: Current.user, as_of: @as_of, **allocator_query)
      @buckets = submitted_buckets || @allocator.buckets
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("breadcrumbs.planning"), planning_path ],
        [ t("breadcrumbs.payday_allocator"), nil ]
      ]
    end

    def allocator_query
      {
        entry_id: params[:entry_id],
        amount: params[:amount]
      }
    end

    def bucket_rows
      nested_rows(params[:payday_buckets]).map do |row|
        row.permit(:id, :name, :percent, :destination_account_id)
      end
    end

    def nested_rows(raw)
      return [] if raw.blank?
      return raw if raw.is_a?(Array)

      raw.respond_to?(:values) ? raw.values : Array(raw)
    end

    def submitted_buckets
      return if params[:payday_buckets].blank? || @bucket_errors.blank?

      bucket_rows.each_with_index.map do |row, index|
        PaydayBucket.new(
          family: Current.family,
          id: row[:id],
          name: row[:name],
          percent: row[:percent],
          position: index,
          destination_account_id: row[:destination_account_id]
        )
      end
    end

    def accessible_account_ids
      Current.user.finance_accounts.visible.included_in_reports.pluck(:id)
    end
end
