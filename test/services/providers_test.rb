require "test_helper"

class ProvidersTest < ActiveSupport::TestCase
  FakeClient = Struct.new(:catalog) do
    def list(path, key)
      catalog.fetch(key)
    end
  end

  test "DigitalOcean missing region is unknown rather than proven shortage" do
    client = FakeClient.new({"regions" => [{"slug" => "nyc1", "available" => true, "sizes" => ["s-2vcpu-4gb"]}, {"slug" => "ams3", "available" => true, "sizes" => []}], "sizes" => [{"slug" => "s-2vcpu-4gb", "vcpus" => 2, "memory" => 4096, "price_monthly" => 24, "regions" => ["nyc1"], "available" => true}]})
    rows = Providers::Digitalocean.new(client).rows
    assert_equal ["available", "unknown"], rows.map { |row| row[:state] }
  end

  test "DigitalOcean requires consistent regional evidence and honors explicit negative flags" do
    size = {"slug" => "s-2vcpu-4gb", "vcpus" => 2, "memory" => 4096, "price_monthly" => 24, "regions" => ["nyc1"], "available" => true}
    region = {"slug" => "nyc1", "available" => true, "sizes" => [size.fetch("slug")]}
    cases = [
      [size, region.merge("available" => false), "unavailable"],
      [size.merge("available" => false), region, "unavailable"],
      [size, region.merge("sizes" => []), "unknown"],
      [size.merge("regions" => []), region, "unknown"],
      [size.except("regions"), region, "unknown"],
      [size.merge("regions" => nil), region, "unknown"],
      [size, region.except("sizes"), "unknown"],
      [size, region.except("available"), "unknown"],
      [size.except("available"), region, "unknown"]
    ]
    cases.each do |candidate, location, expected|
      rows = Providers::Digitalocean.new(FakeClient.new({"regions" => [location], "sizes" => [candidate]})).rows
      assert_equal expected, rows.first.fetch(:state)
    end
  end

  test "DigitalOcean region-only size identifiers do not create invented capacity or prices" do
    size = {"slug" => "s-2vcpu-4gb", "vcpus" => 2, "memory" => 4096, "price_monthly" => 24, "regions" => ["nyc1"], "available" => true}
    region = {"slug" => "nyc1", "available" => true, "sizes" => [size.fetch("slug"), "catalog-omitted-size"]}
    rows = Providers::Digitalocean.new(FakeClient.new({"regions" => [region], "sizes" => [size]})).rows
    assert_equal [size.fetch("slug")], rows.map { |row| row.fetch(:server_type) }
    assert_equal "available", rows.first.fetch(:state)
    assert_equal 24, rows.first.fetch(:monthly_price)
  end

  test "Hetzner future retirement does not discard current availability" do
    client = FakeClient.new({"server_types" => [{"name" => "cx23", "cores" => 2, "memory" => 4, "architecture" => "x86", "prices" => [], "locations" => [{"name" => "fsn1", "available" => true, "deprecation" => {"unavailable_after" => 1.day.from_now.iso8601}}, {"name" => "nbg1", "available" => false, "deprecation" => {"unavailable_after" => 1.day.ago.iso8601}}]}]})
    assert_equal ["available", "not_offered"], Providers::Hetzner.new(client).rows.map { |row| row[:state] }
  end
end
