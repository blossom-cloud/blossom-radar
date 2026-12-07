Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    policy.script_src :self, "https://analytics.blossom88.com"
    policy.connect_src :self, "https://analytics.blossom88.com"
    policy.style_src :self, :unsafe_inline
    policy.img_src :self, :data
    policy.font_src :self
    policy.object_src :none
    policy.base_uri :self
    policy.frame_ancestors :none
  end
end
