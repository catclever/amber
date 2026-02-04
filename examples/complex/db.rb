# frozen_string_literal: true
require "json"

module ComplexExample
  class MockDB
    DATA_FILE = File.join(__dir__, "data.json")

    def self.load_data
      @data ||= JSON.parse(File.read(DATA_FILE), symbolize_names: true)
    end

    def self.find_user(id)
      load_data[:users].find { |u| u[:id] == id }
    end

    def self.find_product(id)
      load_data[:products].find { |p| p[:id] == id }
    end

    def self.find_warehouse(id)
      load_data[:warehouses].find { |w| w[:id] == id }
    end

    def self.find_coupon(code)
      load_data[:coupons].find { |c| c[:code] == code }
    end

    # Simulate expensive inventory check
    def self.check_inventory(warehouse_id, product_id, qty)
      warehouse = find_warehouse(warehouse_id)
      return false unless warehouse
      available = warehouse.dig(:inventory, product_id.to_sym) || 0
      available >= qty
    end

    def self.check_availability(item)
      product = find_product(item[:product_id])
      
      unless product
        return HyperEngine::Failure.new("Unknown Product", item)
      end

      has_stock = check_inventory(product[:warehouse_id], item[:product_id], item[:qty])
      
      unless has_stock
        return HyperEngine::Failure.new("Out of Stock", item)
      end

      # Success: Return enriched data
      {
        product_id: item[:product_id],
        in_stock: true,
        warehouse: product[:warehouse_id]
      }
    end
  end
end
