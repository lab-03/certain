class PropertyInstallmentPlansController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!

  def create
    plan = @property.installment_plan || @property.build_installment_plan
    plan.assign_attributes(plan_params)
    PropertyInstallmentPlan.transaction do
      plan.save!
      plan.generate_schedule!
    end
    redirect_to_property_tab("installments", notice: t(".saved"))
  rescue ActiveRecord::RecordInvalid, ArgumentError => e
    redirect_to_property_tab("installments", alert: e.message)
  end

  def update
    create
  end

  def destroy
    @property.installment_plan&.destroy!
    redirect_to_property_tab("installments", notice: t(".destroyed"))
  end

  private
    def plan_params
      params.require(:property_installment_plan).permit(
        :total_amount, :down_payment, :frequency, :installment_count, :start_date, :notes,
        :payee, :grace_period_days, :extra_amount, :extra_frequency, :extra_count
      )
    end
end
