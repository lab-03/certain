require "faraday"
require "nokogiri"

class Gold::PriceFetcher
  USER_AGENT = "Mozilla/5.0 (compatible; CertainGoldPriceFetcher/1.0)"
  OPEN_TIMEOUT = 5
  READ_TIMEOUT = 10
  UNIT_TO_KARAT = {
    "24" => "24k",
    "21" => "21k",
    "18" => "18k",
    "pound" => "gold_pound"
  }.freeze

  SOURCES = [
    { key: "isagha", name: "iSagha", url: "https://market.isagha.com/", parser: :parse_isagha },
    { key: "gold_price_today", name: "Gold Price Today", url: "https://www.gold-price-today.com/egypt/", parser: :parse_gold_price_today }
  ].freeze

  Result = Data.define(:source, :quotes, :fetched_at)

  def fetch
    errors = []

    SOURCES.each do |source|
      html = download(source[:url])
      quotes = send(source[:parser], html)
      GoldPriceSnapshot.validate_board!(quotes)
      return Result.new(source: source[:name], quotes: quotes, fetched_at: Time.current)
    rescue => e
      errors << "#{source[:name]}: #{e.class} #{e.message}"
    end

    raise FetchError, errors.join("; ").presence || "No gold price sources succeeded"
  end

  def parse_isagha(html)
    document = Nokogiri::HTML(html)
    board = document.at_css('tbody[data-testid="board-gold"]')
    raise ParseError, "iSagha gold board was not found" if board.nil?

    quotes = {}
    board.css('tr[data-testid="board-row"]').each do |row|
      karat = UNIT_TO_KARAT[row["data-unit"].to_s]
      next if karat.blank?

      quotes[karat] = {
        dealer_buy_price: parse_price(row.at_css('[data-testid="board-buy"]')&.text),
        dealer_sell_price: parse_price(row.at_css('[data-testid="board-sell"]')&.text)
      }
    end

    quotes
  end

  def parse_gold_price_today(html)
    document = Nokogiri::HTML(html)
    table = document.at_css('table[data-price-block="countries"]')
    raise ParseError, "Gold Price Today table was not found" if table.nil?

    headers = table.css("thead th").map { |header| header.text.to_s.gsub(/\s+/, " ").strip }
    sell_index = headers.index { |header| header.include?("سعر البيع") }
    buy_index = headers.index { |header| header.include?("سعر الشراء") }
    raise ParseError, "Gold Price Today buy/sell headers were not found" if sell_index.nil? || buy_index.nil?

    quotes = {}
    table.css("tbody tr").each do |row|
      cells = row.css("td")
      next if cells.size <= [ sell_index, buy_index ].max

      karat = karat_from_label(cells[0].text)
      next if karat.blank?

      quotes[karat] = {
        dealer_buy_price: parse_price(cells[buy_index].text),
        dealer_sell_price: parse_price(cells[sell_index].text)
      }
    end

    quotes
  end

  class FetchError < StandardError; end
  class ParseError < StandardError; end

  private
    def download(url)
      response = connection.get(url)
      raise FetchError, "HTTP #{response.status} from #{url}" unless response.success?

      response.body.to_s
    end

    def connection
      @connection ||= Faraday.new do |faraday|
        faraday.headers["User-Agent"] = USER_AGENT
        faraday.options.open_timeout = OPEN_TIMEOUT
        faraday.options.timeout = READ_TIMEOUT
        faraday.adapter Faraday.default_adapter
      end
    end

    def karat_from_label(label)
      text = label.to_s.gsub(/\s+/, " ").strip
      return "gold_pound" if text.include?("الجنيه الذهب") || text.include?("جنيه ذهب")
      return "24k" if text.include?("عيار 24")
      return "21k" if text.include?("عيار 21")
      return "18k" if text.include?("عيار 18")

      nil
    end

    def parse_price(text)
      cleaned = text.to_s.tr("٠١٢٣٤٥٦٧٨٩", "0123456789").gsub(/[^\d.]/, "")
      raise ParseError, "Price was blank" if cleaned.blank?

      BigDecimal(cleaned)
    end
end
