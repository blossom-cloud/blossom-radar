require "test_helper"

class RadarViewsTest < ActionDispatch::IntegrationTest
  setup do
    @source = Source.create!(key: "views-fixture", provider: "hetzner", primary: true, enabled: true, last_success_at: Time.current)
    week = {first_seen_at: 8.days.ago, last_seen_at: Time.current}
    observe(server_type: "cpx22", monthly_price: 19.49, **week)
    observe(server_type: "cx23", monthly_price: 5.49, state: "unavailable", **week)
    observe(server_type: "cax11", architecture: "arm", monthly_price: 5.99, **week)
    observe(server_type: "retired-eligible", memory_bytes: 8.gigabytes, monthly_price: 5.49, state: "not_offered", **week)
    observe(server_type: "stale-eligible", memory_bytes: 8.gigabytes, monthly_price: 3.29, first_seen_at: 40.days.ago, last_seen_at: 39.days.ago)
  end

  test "the picks strip explains the pick against cheaper supply" do
    get "/?architecture=all"
    assert_response :success
    assert_select ".pick-card .pick-main a", "cpx22"
    assert_select ".pick-alt", /Cheapest is cx23 at €5\.49: available 0\.0%/
    assert_select ".pick-alt", /Arm option is cax11 at €5\.99: available 100\.0%/
  end

  test "sizes that cannot be ordered are hidden but counted, never dropped" do
    get "/?architecture=x86"
    assert_equal %w[cpx22 cx23], shown_sizes
    assert_select "label.check", /Show inactive \(2\)/
    assert_select ".table-foot", /Not offered in fsn1: retired-eligible/
    assert_select ".table-foot", /1 size with no data/

    get "/?architecture=x86&not_offered=1&sort=price&dir=asc"
    assert_equal %w[stale-eligible cx23 retired-eligible cpx22], shown_sizes
  end

  test "filters hide rows the page already holds, so the browser can change them without a request" do
    get "/?architecture=all&not_offered=1&q=C"
    assert_equal %w[cpx22 cx23 cax11], shown_sizes
    assert_select ".size-table tbody tr", 5
    assert_select ".size-table tbody tr[hidden][data-name=stale-eligible][data-arch=x86][data-vcpus='2.0'][data-memory='8.0']"
    assert_select ".size-table tbody tr[data-name=cpx22][data-pick][data-state=available][data-price='19.49']"
    assert_select ".filter-row input[name=q][form=filters][value=C]"
    assert_select "[data-count=offered]", "3"
    assert_select "[data-empty][hidden]"
    assert_select ".size-table tbody tr[data-name=cax11] .arch-chip:not([hidden])", "Arm"

    get "/?architecture=all&price=10&now=unavailable"
    assert_equal %w[cx23], shown_sizes
    assert_select ".filter-row select[name=price] option[selected]", "≤ €10"
    assert_select ".filter-row select[name=now] option", 3
    assert_select ".filter-row a[data-clear-filters]:not([hidden])", "Clear filters"

    get "/?architecture=all&available=99"
    assert_equal %w[cpx22 cax11], shown_sizes
    assert_select ".size-table tbody tr[data-name=cx23][data-available='0.0'][hidden]"

    get "/?architecture=arm&picks=1"
    assert_empty shown_sizes
    assert_select "[data-empty]:not([hidden]) [data-empty-kind=picks]:not([hidden])"
    assert_select ".pick-alt[data-arch-show='arm all']:not([hidden])", /Arm option is cax11/
  end

  test "retired capacity ranges and unknown minimums fall back to every size" do
    get "/?cpu=2-4&memory=bogus"
    assert_equal %w[cpx22 cx23], shown_sizes
  end

  test "architecture filter and region comparison label what they show" do
    get "/?architecture=all"
    assert_select ".size-table thead th", {text: "Arch", count: 0}
    get "/?view=compare&architecture=all"
    assert_select ".heat thead th", /Falkenstein/
    assert_select ".heat td.pick"

    get "/?view=compare&picks=1"
    assert_select ".heat.picks-only tbody tr:not([hidden]) th", /cpx22/
    assert_select ".heat tbody tr:not([hidden])", 1
    assert_select "[data-count=sizes]", "1"
  end

  test "DigitalOcean explains API listings and labels unconfirmed sizes without claiming a shortage" do
    source = Source.create!(key: "do-views-fixture", provider: "digitalocean", primary: true, enabled: true, last_success_at: Time.current)
    attrs = {region: "nyc3", architecture: "x86", vcpus: 2, memory_bytes: 4.gigabytes, monthly_price: 24,
             currency: "USD", price_basis: "list", first_seen_at: 8.days.ago, last_seen_at: Time.current}
    source.observations.create!(**attrs, server_type: "s-2vcpu-4gb", state: "available")
    source.observations.create!(**attrs, server_type: "s-unconfirmed", state: "unknown")
    get "/?provider=digitalocean&not_offered=1"
    assert_response :success
    assert_select ".provider-note", /Gaps mean Radar has no confirmed availability data/
    assert_select ".size-table .status.available", "Reported available"
    assert_select ".size-table .status.unknown", "Not confirmed"
    assert_select ".size-table .status.unavailable", 0
    assert_select ".page-head p", /API-reported availability/
    assert_select "label.check", /Include unconfirmed/
    get "/history/digitalocean/nyc3/s-unconfirmed"
    assert_select "h2", "API-reported availability"
    assert_select ".stats .status.unknown", "Not confirmed"
    assert_select ".provider-note", 1
    get "/?provider=digitalocean&view=compare"
    assert_select ".heat-scroll[aria-label='API-reported Server availability by region']"
    get "/?provider=hetzner"
    assert_select ".provider-note", 0
    assert_select ".size-table .status.available", "Available"
  end

  test "refreshes render the selected results and use the public collection timestamp" do
    get "/?view=compare&q=cpx&radar_fragment=1"
    assert_response :success
    assert_includes response.headers.fetch("Cache-Control"), "no-store"
    assert_select "main, head, #theme", 0
    assert_select "#radar-results[data-provider=hetzner][data-observed-at='#{@source.last_success_at.iso8601}']"
    assert_select "[data-filter-table] tbody tr:not([hidden])", 1
    assert_select "[data-filter-table] tbody tr:not([hidden])[data-name=cpx22]"

    @source.update!(last_success_at: 10.seconds.from_now)
    get "/history/hetzner/fsn1/cpx22"
    assert_select "main #radar-results[data-observed-at='#{@source.last_success_at.iso8601}']"
    get "/history/hetzner/fsn1/cpx22?radar_fragment=1"
    assert_select "main, head, #theme", 0
    assert_select "#radar-results .stats .status.available", "Available"
    assert_select "#radar-results details summary", "Observation intervals"
  end

  test "a missed collection sets refresh deadlines for the timeline and stale supply" do
    last_seen = Time.current.change(usec: 0)
    @source.update!(last_success_at: last_seen)
    @source.observations.where(server_type: "cpx22").update_all(last_seen_at: last_seen, interval_seconds: 60)
    path = "/history/hetzner/fsn1/cpx22?radar_fragment=1"

    travel_to last_seen + 50.seconds do
      get path
      assert_select "#radar-results[data-refresh-in='10000']"
    end
    travel_to last_seen + 1.minute + 10.seconds do
      get path
      assert_select "#radar-results[data-refresh-in='7130000']"
      assert_select ".stats .status.available"
      assert_select "[data-local-range][data-label=Unknown]"
    end
    travel_to last_seen + 2.hours + 1.second do
      get path
      assert_select "#radar-results:not([data-refresh-in])"
      assert_select ".stats .status.unknown"
    end
  end

  private

  def shown_sizes
    css_select(".size-table tbody tr:not([hidden]) th a").map(&:text)
  end

  def observe(**attrs)
    @source.observations.create!({region: "fsn1", architecture: "x86", state: "available", vcpus: 2, memory_bytes: 4.gigabytes, currency: "EUR", price_basis: "gross"}.merge(attrs))
  end
end
