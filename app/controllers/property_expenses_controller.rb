class PropertyExpensesController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_expense, only: %i[update destroy]

  def create
    expense = @property.expenses.create!(expense_params)
    attach_files(expense)
    redirect_to_property_tab("expenses", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid, PropertyAttachment::Upload::Invalid => e
    redirect_to_property_tab("expenses", alert: e.message)
  end

  def update
    @expense.update!(expense_params)
    redirect_to_property_tab("expenses", notice: t(".updated"))
  rescue ActiveRecord::RecordInvalid => e
    redirect_to_property_tab("expenses", alert: e.record.errors.full_messages.to_sentence)
  end

  def destroy
    @expense.destroy!
    redirect_to_property_tab("expenses", notice: t(".destroyed"))
  end

  private
    def set_expense
      @expense = @property.expenses.find(params[:id])
    end

    def expense_params
      params.require(:property_expense).permit(:category, :amount, :incurred_on, :notes)
    end

    def attach_files(record)
      files = Array.wrap(params[:attachments]).compact_blank
      return if files.empty?

      PropertyAttachment::Upload.new(record).call(files, category: "receipts")
    end
end
