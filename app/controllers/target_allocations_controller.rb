class TargetAllocationsController < ApplicationController
  before_action :require_non_guest!, only: :update

  def show
    load_allocation
  end

  def update
    @allocation = TargetAllocation.new(user: Current.user)
    @allocation.save_buckets!(bucket_rows, accessible_account_ids: accessible_account_ids)
    redirect_to target_allocation_path, notice: t(".success")
  rescue ActiveRecord::RecordInvalid => error
    @bucket_errors = error.record.errors
    load_allocation
    flash.now[:alert] = t(".failure")
    render :show, status: :unprocessable_entity
  end

  private
    def load_allocation
      @as_of = Date.current
      @allocation ||= TargetAllocation.new(user: Current.user, as_of: @as_of)
      @contribution_amount = contribution_amount
      @contribution_plan = @contribution_amount ? @allocation.contribution_plan(@contribution_amount) : []
      @buckets = submitted_buckets || form_buckets
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("breadcrumbs.planning"), planning_path ],
        [ t("breadcrumbs.target_allocation"), nil ]
      ]
    end

    def contribution_amount
      raw = params[:contribution].to_s.strip
      return if raw.blank?
      return unless raw.match?(PaydayAllocator::AMOUNT_FORMAT)

      amount = raw.to_d
      amount.positive? ? amount : nil
    end

    def bucket_rows
      nested_rows(params[:allocation_buckets]).map do |row|
        row.permit(:id, :name, :target_percent, account_ids: [], holding_keys: [])
      end
    end

    def nested_rows(raw)
      return [] if raw.blank?
      return raw if raw.is_a?(Array)

      raw.respond_to?(:values) ? raw.values : Array(raw)
    end

    def submitted_buckets
      return if params[:allocation_buckets].blank? || @bucket_errors.blank?

      bucket_rows.each_with_index.map do |row, index|
        AllocationBucket.new(
          family: Current.family,
          id: row[:id],
          name: row[:name],
          target_percent: row[:target_percent],
          position: index
        )
      end
    end

    def form_buckets
      existing = @allocation.buckets
      extras = [ AllocationBucket.new(family: Current.family), AllocationBucket.new(family: Current.family) ]
      existing + extras
    end

    def accessible_account_ids
      Current.user.finance_accounts.visible.included_in_reports.pluck(:id)
    end
end
