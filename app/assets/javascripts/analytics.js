// Keep filters and query-based credentials out of analytics URLs and referrers.
window.radarAnalyticsBeforeSend = function (_type, payload) {
  const withoutParameters = value => typeof value === "string" ? value.split(/[?#]/, 1)[0] : value;

  return {
    ...payload,
    url: withoutParameters(payload.url),
    referrer: withoutParameters(payload.referrer),
    title: "Blossom Radar"
  };
};
