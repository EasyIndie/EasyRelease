#!/usr/bin/env ruby
# frozen_string_literal: true
require 'json'
require_relative '../../lib/play_client'

package, key_file, out_dir = ARGV
abort 'usage error' if package.nil? || key_file.nil? || out_dir.nil?
manifest = { schema: 1, platform: 'android', type: 'play-auth-check', package_name: package, status: 'ok' }
ok = true
begin
  client = PlayClient::Client.new(key_file)
  manifest[:token] = true
  edit = client.api('POST', "/applications/#{URI.encode_www_form_component(package)}/edits", {})
  eid = edit.fetch('id')
  manifest[:edit_create] = true
  begin
    listings = client.api('GET', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}/listings")
    manifest[:listings_read] = true
    tracks = client.api('GET', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}/tracks")
    manifest[:tracks_read] = true
    existing = (listings['listings'] || []).first
    store_presence = true
    if existing
      body = { language: existing['language'] }
      %w[title shortDescription fullDescription].each { |k| body[k.to_sym] = existing[k] if existing[k] }
      begin
        client.api('PATCH', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}/listings/#{existing['language']}", body)
        client.api('POST', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}:commit", nil, timeout: 120)
        manifest[:commit_id] = 'ok'
        eid = nil
      rescue PlayClient::Error => e
        store_presence = false
        manifest[:store_presence_error] = e.message
      end
    end
    manifest[:store_presence] = store_presence
  rescue PlayClient::Error => e
    manifest[:api_error] = e.message
    ok = false
    manifest[:store_presence] = false
  ensure
    if eid
      begin
        client.api('DELETE', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}")
      rescue StandardError
        nil
      end
    end
  end
rescue StandardError => e
  manifest[:token] = false if manifest[:token].nil?
  manifest[:error] = e.message
  ok = false
  manifest[:store_presence] = false
end
manifest[:ok] = ok
manifest[:status] = ok ? 'ok' : 'failed'
File.write(File.join(out_dir, 'play-auth-check-manifest.json'), JSON.pretty_generate(manifest) + "\n")
puts "ok=#{ok}"
puts "store_presence=#{manifest[:store_presence]}"
exit(ok ? 0 : 1)
