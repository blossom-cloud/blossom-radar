(() => {
  const localizeTimes = () => {
    try {
      const format = new Intl.DateTimeFormat(undefined, {
        month: "short", day: "numeric", hour: "numeric", minute: "2-digit",
        timeZoneName: "short",
      });
      const detailed = new Intl.DateTimeFormat(undefined, {
        year: "numeric", month: "short", day: "numeric", hour: "numeric",
        minute: "2-digit", timeZoneName: "short",
      });
      document.querySelectorAll("time[data-local-time]").forEach((element) => {
        const time = new Date(element.dateTime);
        if (Number.isNaN(time.getTime())) return;
        element.textContent = format.format(time);
        element.title = detailed.format(time);
      });
      document.querySelectorAll("[data-local-range]").forEach((element) => {
        const start = new Date(element.dataset.start);
        const finish = new Date(element.dataset.finish);
        if (Number.isNaN(start.getTime()) || Number.isNaN(finish.getTime())) return;
        const duration = `${element.dataset.label} for ${element.dataset.duration}`;
        element.dataset.tooltip = `${duration}\n${detailed.format(start)} – ${detailed.format(finish)}`;
        element.setAttribute("aria-label", element.dataset.tooltip.replace("\n", ": "));
        element.title = element.dataset.tooltipBound ? "" : element.dataset.tooltip;
      });
      const zone = format.formatToParts(new Date()).find(part => part.type === "timeZoneName").value;
      document.querySelectorAll("[data-time-zone]").forEach(element => { element.textContent = zone; });
      document.querySelectorAll("[data-time-zone-name]").forEach(element => {
        element.textContent = format.resolvedOptions().timeZone.replaceAll("_", " ");
      });
    } catch (_) {
      // Keep the server-rendered UTC fallback when Intl is unavailable.
    }
  };
  const bindTimelines = (results, signal) => {
    const periods = results.querySelectorAll("[data-local-range]");
    if (!periods.length) return;
    const tooltip = document.createElement("div");
    tooltip.className = "period-tooltip";
    tooltip.hidden = true;
    tooltip.setAttribute("aria-hidden", "true"); // Each button already exposes the same description.
    const heading = document.createElement("strong");
    const range = document.createElement("span");
    tooltip.append(heading, range);
    document.body.append(tooltip);
    let hideTimer;
    const hide = () => { clearTimeout(hideTimer); tooltip.hidden = true; };
    const hideLater = () => { clearTimeout(hideTimer); hideTimer = setTimeout(hide, 300); };
    const show = (period) => {
      clearTimeout(hideTimer);
      const [summary, dates] = (period.dataset.tooltip || period.title).split("\n");
      heading.textContent = summary;
      range.textContent = dates || "";
      tooltip.style.left = "8px";
      tooltip.hidden = false;
      const box = period.getBoundingClientRect();
      const width = tooltip.offsetWidth;
      const height = tooltip.offsetHeight;
      tooltip.dataset.placement = box.top >= height + 16 ? "above" : "below";
      tooltip.style.left = `${Math.max(8, Math.min(box.left + box.width / 2 - width / 2, innerWidth - width - 8))}px`;
      tooltip.style.top = `${box.top >= height + 16 ? box.top - height - 8 : box.bottom + 8}px`;
    };
    periods.forEach((period) => {
      period.dataset.tooltip ||= period.title;
      period.dataset.tooltipBound = "true";
      period.title = "";
      period.addEventListener("pointerenter", () => show(period));
      period.addEventListener("pointerleave", () => { if (document.activeElement !== period) hideLater(); });
      period.addEventListener("focus", () => show(period));
      period.addEventListener("blur", hide);
      period.addEventListener("click", () => show(period));
    });
    tooltip.addEventListener("pointerenter", () => clearTimeout(hideTimer));
    tooltip.addEventListener("pointerleave", () => { if (!document.activeElement.matches("[data-local-range]")) hideLater(); });
    document.addEventListener("pointerdown", event => { if (!event.target.closest("[data-local-range]") && !tooltip.contains(event.target)) hide(); }, { signal });
    document.addEventListener("keydown", event => { if (event.key === "Escape") hide(); }, { signal });
    window.addEventListener("scroll", hide, { capture: true, signal });
    window.addEventListener("resize", hide, { signal });
    signal.addEventListener("abort", () => { hide(); tooltip.remove(); }, { once: true });
  };

  // Architecture, picks, the filters above the columns and sorting only narrow or reorder rows the server already
  // sent, so they apply here without a request. Region and "show not offered" change which sizes are loaded, so they navigate.
  // RadarController#matches? and #sort_bars are the same rules for the first render and for browsers without scripts.
  const bindFilters = (results, signal) => {
    const form = results.querySelector("#filters");
    if (!form) return;
    const table = results.querySelector("[data-filter-table]");
    form.querySelector("button[type=submit]").hidden = true;
    results.querySelector("#filter-help").hidden = false;
    const field = (name) => form.elements.namedItem(name);
    try {
      const focused = sessionStorage.getItem("radar-filter-focus");
      sessionStorage.removeItem("radar-filter-focus");
      if (focused && field(focused)) field(focused).focus({ preventScroll: true });
    } catch (_) {}

    const body = table && table.tBodies[0];
    const rows = body ? Array.from(body.rows) : [];
    const architectures = results.querySelector("[data-architectures]");
    const sorted = table && table.querySelector("th[aria-sort]:not([aria-sort=none]) a[data-sort]");
    const state = {
      architecture: architectures ? architectures.querySelector("[aria-current]").dataset.architecture : "all",
      sort: sorted ? sorted.dataset.sort : null,
      dir: sorted && sorted.closest("th").getAttribute("aria-sort") === "descending" ? "desc" : "asc",
    };
    // Compare regions has no price, supply or availability column; it leaves those where the address has them.
    const columns = ["q", "cpu", "memory", "price", "now", "available"].filter((name) => field(name));
    const keys = columns.concat("picks", architectures ? ["architecture"] : [], state.sort ? ["sort", "dir"] : []);
    const value = (name) => (field(name) ? field(name).value.trim() : "");
    const values = () => ({
      ...Object.fromEntries(columns.map((name) => [name, value(name)])),
      picks: field("picks").checked ? "1" : "",
      architecture: architectures && state.architecture !== architectures.dataset.default ? state.architecture : "",
      sort: state.sort === "size" ? "" : state.sort,
      dir: state.dir === "desc" ? "desc" : "",
    });
    const overlay = (href, names, current) => {
      const url = new URL(href, location.href);
      names.forEach((name) => {
        if (current[name]) url.searchParams.set(name, current[name]);
        else url.searchParams.delete(name);
      });
      return url;
    };
    const nextDir = (key) => {
      if (key === state.sort) return state.dir === "asc" ? "desc" : "asc";
      return key === "availability" ? "desc" : "asc";
    };

    // Every row links to its history, so links catch up once typing pauses; the address bar follows at once.
    let pending;
    const syncLinks = () => {
      const current = values();
      results.querySelectorAll("a[data-carry]").forEach((link) => {
        const carried = link.dataset.carry.split(" ").filter((name) => keys.includes(name));
        const url = overlay(link.href, carried, current);
        if (link.dataset.sort) {
          url.searchParams.set("sort", link.dataset.sort);
          url.searchParams.set("dir", nextDir(link.dataset.sort));
        }
        link.href = url;
      });
    };
    const sync = () => {
      history.replaceState(history.state, "", overlay(location.href, keys, values()));
      clearTimeout(pending);
      pending = setTimeout(flush, 150);
    };
    const flush = () => {
      if (!pending) return;
      clearTimeout(pending);
      pending = null;
      syncLinks();
    };
    // A link followed right after a filter change must already carry it.
    ["pointerdown", "keydown", "focusin"].forEach((type) => results.addEventListener(type, flush, true));

    const apply = () => {
      const q = value("q").toLowerCase();
      const cpu = Number(value("cpu")) || 0;
      const memory = Number(value("memory")) || 0;
      const price = Number(value("price")) || Infinity;
      const now = value("now");
      const available = Number(value("available")) || 0;
      const picks = field("picks").checked;
      const count = { sizes: 0, offered: 0, available: 0 };
      rows.forEach((row) => {
        const data = row.dataset;
        const match = (state.architecture === "all" || data.arch === state.architecture)
          && data.name.includes(q) && Number(data.vcpus) >= cpu && Number(data.memory) >= memory
          && (!picks || "pick" in data) && (price === Infinity || Number(data.price) <= price)
          && (!now || data.state === now) && (!available || Number(data.available) >= available);
        row.hidden = !match;
        if (!match) return;
        count.sizes += 1;
        if (data.state === "available" || data.state === "unavailable") count.offered += 1;
        if (data.state === "available") count.available += 1;
      });
      results.querySelectorAll("[data-count]").forEach((element) => {
        const number = count[element.dataset.count];
        element.textContent = number;
        const noun = element.parentElement.querySelector("[data-noun]");
        if (noun) noun.textContent = number === 1 ? "size" : "sizes";
      });
      if (architectures) {
        results.querySelectorAll("[data-arch-show]").forEach((element) => {
          element.hidden = !element.dataset.archShow.split(" ").includes(state.architecture);
        });
        architectures.querySelectorAll("a").forEach((link) => {
          if (link.dataset.architecture === state.architecture) link.setAttribute("aria-current", "page");
          else link.removeAttribute("aria-current");
        });
      }
      results.querySelectorAll("[data-picks-show]").forEach((element) => { element.hidden = !picks; });
      const active = picks || columns.some((name) => value(name));
      results.querySelectorAll("[data-filters-active]").forEach((element) => { element.hidden = !active; });
      if (table) table.classList.toggle("picks-only", picks);
      const empty = results.querySelector("[data-empty]");
      if (empty) {
        empty.hidden = count.sizes > 0;
        empty.querySelectorAll("[data-empty-kind]").forEach((kind) => {
          kind.hidden = (kind.dataset.emptyKind === "picks") !== picks;
        });
      }
      sync();
    };

    const sort = () => {
      const sign = state.dir === "desc" ? -1 : 1;
      const index = (row) => Number(row.dataset.index);
      const number = (row) => (state.sort in row.dataset ? Number(row.dataset[state.sort]) : null);
      // Missing prices or availability sort last in either direction; ties keep the size order.
      rows.sort((a, b) => {
        if (state.sort === "size") return sign * (index(a) - index(b));
        const x = number(a);
        const y = number(b);
        if (x === null || y === null) return (x === null) - (y === null) || index(a) - index(b);
        return sign * (x - y) || index(a) - index(b);
      });
      body.append(...rows);
      table.querySelectorAll("th[aria-sort]").forEach((header) => {
        const current = header.querySelector("a[data-sort]").dataset.sort === state.sort;
        header.setAttribute("aria-sort", current ? (state.dir === "asc" ? "ascending" : "descending") : "none");
      });
      sync();
    };

    const navigate = (name, chosen) => {
      const url = overlay(location.href, keys, values());
      if (chosen) url.searchParams.set(name, chosen);
      else url.searchParams.delete(name);
      try {
        sessionStorage.setItem("radar-filter-focus", name);
      } catch (_) {}
      location.assign(url);
    };

    // The column filters belong to the form without being inside it.
    results.addEventListener("input", (event) => {
      if (event.target.form === form && event.target.name === "q") apply();
    });
    results.addEventListener("change", (event) => {
      const target = event.target;
      if (target.form !== form) return;
      if (target.name === "region") navigate("region", target.value);
      else if (target.name === "not_offered") navigate("not_offered", target.checked ? "1" : "");
      else apply();
    });
    form.addEventListener("submit", (event) => {
      event.preventDefault();
      apply();
    });
    results.addEventListener("click", (event) => {
      if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      const link = event.target.closest && event.target.closest("a[data-architecture], a[data-sort], a[data-clear-filters]");
      if (!link) return;
      event.preventDefault();
      if (link.dataset.architecture) {
        state.architecture = link.dataset.architecture;
        apply();
      } else if (link.dataset.sort) {
        state.dir = nextDir(link.dataset.sort);
        state.sort = link.dataset.sort;
        sort();
      } else {
        columns.forEach((name) => { field(name).value = ""; });
        field("picks").checked = false;
        apply();
      }
    });
    // Browsers restore form fields after a reload or when coming back, so read them again once the page shows.
    apply();
    window.addEventListener("pageshow", apply, { signal });
    signal.addEventListener("abort", () => clearTimeout(pending), { once: true });
  };

  const focusKey = (element) => {
    if (element.id) return element.id;
    if (element.name) return element.name;
    const row = element.closest("[data-name]")?.dataset.name;
    if (element.matches("[data-local-range]")) return JSON.stringify([row, element.dataset.start]);
    if (element.matches("a[href]")) {
      const { pathname, hash } = new URL(element.href);
      // History links show live prices and percentages, so their text can change.
      return JSON.stringify([row, pathname, hash, pathname === "/" ? element.textContent.trim() : null]);
    }
    return element.getAttribute("aria-label") || element.tagName;
  };

  const preserveInteraction = (current, next) => {
    const scrollers = ".heat-scroll, .table-scroll";
    const scrollPositions = Array.from(current.querySelectorAll(scrollers), element => [element.scrollLeft, element.scrollTop]);
    const { scrollX, scrollY } = window;
    const focused = document.activeElement;
    const controls = "a[href], button, input, select, summary, [tabindex]";
    let replacement;
    if (current.contains(focused)) {
      const key = focusKey(focused);
      const matching = (root) => Array.from(root.querySelectorAll(controls)).filter(element => focusKey(element) === key);
      replacement = matching(next)[matching(current).indexOf(focused)] || next;
    }

    // Keep typed whitespace and any selected filter whose option disappeared from the new data.
    const oldSearch = current.querySelector('input[name="q"]');
    const newSearch = next.querySelector('input[name="q"]');
    if (oldSearch && newSearch) newSearch.value = oldSearch.value;
    const selection = oldSearch === focused && newSearch
      ? [oldSearch.selectionStart, oldSearch.selectionEnd, oldSearch.selectionDirection]
      : null;
    current.querySelectorAll("select[name]:not([name=region])").forEach(field => {
      const target = next.querySelector(`select[name="${CSS.escape(field.name)}"]`);
      if (!target || !field.value) return;
      if (!Array.from(target.options).some(option => option.value === field.value)) {
        target.add(field.selectedOptions[0].cloneNode(true));
      }
      target.value = field.value;
    });
    const intervals = next.querySelector("details");
    if (intervals) intervals.open = current.querySelector("details")?.open ?? false;

    return () => {
      next.querySelectorAll(scrollers).forEach((element, index) => {
        if (scrollPositions[index]) element.scrollTo(...scrollPositions[index]);
      });
      window.scrollTo(scrollX, scrollY);
      replacement?.focus({ preventScroll: true });
      if (selection && replacement === newSearch) newSearch.setSelectionRange(...selection);
    };
  };

  const keepResultsCurrent = (initial) => {
    const pollInterval = 30_000;
    let results = initial;
    let listeners;
    let refreshAt;
    let timer;
    let checking = false;
    let delay = pollInterval;

    const bind = () => {
      listeners = new AbortController();
      refreshAt = results.dataset.refreshIn ? Date.now() + Number(results.dataset.refreshIn) : Infinity;
      localizeTimes();
      bindTimelines(results, listeners.signal);
      bindFilters(results, listeners.signal);
    };

    const schedule = () => {
      if (!document.hidden) timer = setTimeout(check, delay - Math.random() * 5_000);
    };

    const check = async () => {
      clearTimeout(timer);
      if (document.hidden || checking) return;
      checking = true;
      const request = new AbortController();
      const timeout = setTimeout(() => request.abort(), 15_000);
      const get = async (url) => {
        const response = await fetch(url, { signal: request.signal, cache: "no-store" });
        if (!response.ok) throw new Error(`Radar update returned ${response.status}`);
        return response;
      };

      try {
        const { provider, observedAt } = results.dataset;
        const { data } = await (await get("/api/v1/providers")).json();
        const status = data.find(entry => entry.provider === provider);
        if (!status) throw new Error("Provider missing from Radar status");
        if (!document.hidden && ((status.observed_at ?? undefined) !== observedAt || Date.now() >= refreshAt)) {
          const currentUrl = location.href;
          const url = new URL(currentUrl);
          const region = results.querySelector('select[name="region"]')?.value;
          if (region) url.searchParams.set("region", region);
          url.searchParams.set("radar_fragment", "1");
          const html = await (await get(url)).text();
          const next = new DOMParser().parseFromString(html, "text/html").querySelector("#radar-results");
          if (next?.dataset.provider !== provider) throw new Error("Radar results missing from update");
          // A filter edit during the request takes precedence over the response.
          if (!document.hidden && location.href === currentUrl) {
            const restore = preserveInteraction(results, next);
            listeners.abort();
            results.replaceWith(next);
            results = next;
            bind();
            restore();
          }
        }
        delay = pollInterval;
      } catch (_) {
        delay = Math.min(delay * 2, 120_000);
      } finally {
        clearTimeout(timeout);
        checking = false;
        schedule();
      }
    };

    bind();
    schedule();
    document.addEventListener("visibilitychange", check);
    window.addEventListener("online", check);
    window.addEventListener("pageshow", event => { if (event.persisted) check(); });
  };

  const results = document.getElementById("radar-results");
  if (results) keepResultsCurrent(results);
  else localizeTimes();
  window.addEventListener("pageshow", localizeTimes);

  const root = document.documentElement;
  const button = document.getElementById("theme");
  const apply = (theme) => {
    root.dataset.theme = theme;
    button.textContent = theme === "dark" ? "Light mode" : "Dark mode";
  };
  try {
    apply(localStorage.getItem("radar-theme") === "light" ? "light" : "dark");
  } catch (_) {
    apply("dark");
  }
  button.addEventListener("click", () => {
    const theme = root.dataset.theme === "dark" ? "light" : "dark";
    apply(theme);
    try {
      localStorage.setItem("radar-theme", theme);
    } catch (_) {}
  });
})();
