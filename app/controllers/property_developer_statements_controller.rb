class PropertyDeveloperStatementsController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!

  def create
    statement = @property.developer_statements.create!(statement_params)
    Array.wrap(line_params).each do |line|
      next if line[:amount].blank?

      statement.lines.create!(line)
    end
    redirect_to_property_tab("installments", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid => e
    redirect_to_property_tab("installments", alert: e.record.errors.full_messages.to_sentence)
  end

  def destroy
    statement = @property.developer_statements.find(params[:id])
    statement.destroy!
    redirect_to_property_tab("installments", notice: t(".destroyed"))
  end

  private
    def statement_params
      params.require(:property_developer_statement).permit(:statement_on, :balance, :notes)
    end

    def line_params
      raw = params[:property_developer_statement_lines]
      return [] if raw.blank?

      Array.wrap(raw).filter_map do |line|
        permitted = line.permit(:occurred_on, :description, :amount, :reference)
        permitted if permitted[:amount].present? || permitted[:description].present? || permitted[:reference].present?
      end
    end
end
