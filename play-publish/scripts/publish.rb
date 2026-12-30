#!/usr/bin/env ruby
# frozen_string_literal: true
require 'digest'
require 'json'
require_relative '../../lib/play_client'

dry_run = ARGV[0] == '--dry-run'
ARGV.shift if dry_run
package, aab, track, status, language, notes, fraction, *rest = ARGV
if dry_run
  key_file = nil
  out_dir = rest[0]
  validate_only = false
else
  key_file, out_dir, validate_only = rest
  validate_only = validate_only == 'true'
end
abort 'usage error' if package.nil? || aab.nil? || track.nil? || status.nil? || out_dir.nil?

sha256 = Digest::SHA256.file(aab).hexdigest
manifest = {
  schema: 1, platform: 'android', type: 'play-publish',
  package_name: package, aab: File.basename(aab), aab_sha256: sha256, track: track,
  release_status: status, release_notes_language: language,
  release_notes_present: !notes.to_s.strip.empty?, dry_run: dry_run, validate_only: validate_only,
  status: 'ok'
}

unless dry_run
  client = PlayClient::Client.new(key_file)
  edit = client.api('POST', "/applications/#{URI.encode_www_form_component(package)}/edits", {})
  eid = edit.fetch('id')
  begin
    bundle = client.upload_resumable(
      "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}/bundles", aab
    )
    version_code = bundle['versionCode'].to_i
    raise PlayClient::Error, 'upload response missing versionCode' if version_code.zero?
    release = { status: status, versionCodes: [version_code.to_s] }
    unless notes.to_s.strip.empty?
      release[:releaseNotes] = [{ language: language, text: notes.to_s.strip }]
    end
    unless fraction.to_s.strip.empty?
      release[:userFraction] = Float(fraction)
    end
    client.api('PUT', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}/tracks/#{URI.encode_www_form_component(track)}",
               { track: track, releases: [release] })
    if validate_only
      client.api('DELETE', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}")
      manifest[:status] = 'validated'
    else
      commit = client.api('POST', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}:commit", nil, timeout: 300)
      manifest[:commit_id] = commit['id']
    end
    manifest[:version_code] = version_code
    puts "version_code=#{version_code}"
  rescue StandardError
    begin
      client.api('DELETE', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}")
    rescue StandardError
      nil
    end
    raise
  end
else
  manifest[:version_code] = 0
  puts 'version_code=0'
end
manifest[:track] = track
manifest[:status] = 'dry-run' if dry_run
puts "track=#{track}"
puts "status=#{manifest[:status] == 'ok' ? status : status}"
File.write(File.join(out_dir, 'play-publish-manifest.json'), JSON.pretty_generate(manifest) + "\n")
