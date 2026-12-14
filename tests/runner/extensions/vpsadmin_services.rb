# frozen_string_literal: true

require 'json'
require 'osvm'
require 'test-runner/hook'

class VpsadminServicesMachine < OsVm::NixosMachine
  def wait_for_vpsadmin_api(timeout: @default_timeout || 300)
    deadline = Time.now + timeout

    loop do
      remaining = deadline - Time.now
      raise OsVm::TimeoutError, 'Timed out waiting for vpsAdmin API' if remaining <= 0

      _, output = wait_until_succeeds(
        'curl --silent --fail-with-body --request OPTIONS --header "Accept: application/json" ' \
        "'http://api.vpsadmin.test/?describe=versions'",
        timeout: remaining.ceil
      )

      begin
        description = JSON.parse(output)
      rescue JSON::ParserError
        description = nil
      end

      response = description.is_a?(Hash) ? description['response'] : nil
      versions = response.is_a?(Hash) ? response['versions'] : nil
      default = response.is_a?(Hash) ? response['default'] : nil
      return true if description.is_a?(Hash) && description['status'] == true &&
                     versions.is_a?(Array) && default.is_a?(String) && !default.empty? && versions.include?(default)

      sleep 1
    end
  end

  def api_ruby(code:, timeout: nil)
    script = <<~CMD
      set -euo pipefail
      api_dir="$(systemctl show -p WorkingDirectory --value vpsadmin-api)"
      api_root="$(dirname "$api_dir")"
      tmp_rb="$(mktemp /tmp/vpsf-status-it-XXXX.rb)"
      trap 'rm -f "$tmp_rb"' EXIT

      cat > "$tmp_rb" <<'RUBY'
      ENV['RACK_ENV'] ||= 'production'
      require 'json'
      Dir.chdir(ENV.fetch('API_DIR'))
      $LOAD_PATH.unshift(File.join(ENV.fetch('API_DIR'), 'lib'))
      require 'vpsadmin'
      plugin_root = File.expand_path('../plugins', ENV.fetch('API_DIR'))
      Dir[File.join(plugin_root, 'outage_reports', 'api', 'models', '*.rb')]
        .sort
        .each { |path| require path }
      #{code}
      RUBY

      API_DIR="$api_dir" "$api_root/ruby-env-wrapped/bin/ruby" "$tmp_rb"
    CMD

    timeout ? succeeds(script, timeout:) : succeeds(script)
  end

  def api_ruby_json(code:, timeout: nil)
    _, output = api_ruby(code:, timeout:)
    JSON.parse(output.to_s.lines.last)
  end
end

TestRunner::Hook.subscribe(:machine_class_for) do |machine_config|
  next unless machine_config.tags.include?('vpsadmin-services')

  VpsadminServicesMachine
end
