class GoldZakatsController < ApplicationController
  def show
    @calculator = Gold::ZakatCalculator.new(family: Current.family, user: Current.user)
    @dealer_buy_prices = GoldPriceSnapshot::KARATS.index_with do |karat|
      GoldPriceSnapshot.latest_for(karat)&.dealer_buy_price
    end
    @breadcrumbs = [
      [ t("breadcrumbs.home"), root_path ],
      [ t("breadcrumbs.gold_zakats"), nil ]
    ]
  end
end
