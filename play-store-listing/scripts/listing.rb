#!/usr/bin/env ruby
# frozen_string_literal: true
require 'digest'
require 'json'
require_relative '../../lib/play_client'

args = ARGV
package, language, play_dir, title, title_file, short_desc, short_file, full_desc, full_file,
  icon, feature, phone_dir, ten_dir, tv_dir, tv_banner, replace_images, key_file, out_dir, validate_only, dry_run = args
abort 'usage error' if package.nil? || language.nil? || out_dir.nil?
replace_images = replace_images == 'true'
validate_only = validate_only == 'true'
dry_run = dry_run == 'true'
base = play_dir.to_s.empty? ? nil : File.join(play_dir, language)

def read_text(inline, file, base, name)
  return inline unless inline.to_s.empty?
  return File.read(file).strip unless file.to_s.empty?
  return File.read(File.join(base, name)).strip if base && File.file?(File.join(base, name))
  nil
end

title = read_text(title, title_file, base, 'title.txt')
short_desc = read_text(short_desc, short_file, base, 'short_description.txt')
full_desc = read_text(full_desc, full_file, base, 'full_description.txt')
icon = File.join(base, 'images/icon.png') if icon.to_s.empty? && base && File.file?(File.join(base, 'images/icon.png'))
feature = File.join(base, 'images/featureGraphic.png') if feature.to_s.empty? && base && File.file?(File.join(base, 'images/featureGraphic.png'))
tv_banner = File.join(base, 'images/tvBanner.png') if tv_banner.to_s.empty? && base && File.file?(File.join(base, 'images/tvBanner.png'))
phone_dir = File.join(base, 'images/phoneScreenshots') if phone_dir.to_s.empty? && base && Dir.exist?(File.join(base, 'images/phoneScreenshots'))
ten_dir = File.join(base, 'images/tenInchScreenshots') if ten_dir.to_s.empty? && base && Dir.exist?(File.join(base, 'images/tenInchScreenshots'))
tv_dir = File.join(base, 'images/tvScreenshots') if tv_dir.to_s.empty? && base && Dir.exist?(File.join(base, 'images/tvScreenshots'))

def png_dir(dir)
  return [] if dir.to_s.empty?
  Dir.glob(File.join(dir, '*.png')).sort
end

images = {
  'icon' => icon.to_s.empty? ? [] : [icon],
  'featureGraphic' => feature.to_s.empty? ? [] : [feature],
  'phoneScreenshots' => png_dir(phone_dir),
  'tenInchScreenshots' => png_dir(ten_dir),
  'tvScreenshots' => png_dir(tv_dir),
  'tvBanner' => tv_banner.to_s.empty? ? [] : [tv_banner]
}
listing = { language: language }
listing[:title] = title unless title.nil?
listing[:shortDescription] = short_desc unless short_desc.nil?
listing[:fullDescription] = full_desc unless full_desc.nil?
images.each_value { |files| files.each { |f| raise "missing image: #{f}" unless File.file?(f) } }

uploaded = []
manifest = {
  schema: 1, platform: 'android', type: 'play-store-listing', package_name: package,
  language: language, title_present: !title.nil?, short_description_present: !short_desc.nil?,
  full_description_present: !full_desc.nil?, images: images.transform_values { |v| v.map { |f| File.basename(f) } },
  dry_run: dry_run, validate_only: validate_only, status: 'ok'
}
if dry_run
  manifest[:status] = 'dry-run'
  puts 'uploaded_count=0'
else
  client = PlayClient::Client.new(key_file)
  edit = client.api('POST', "/applications/#{URI.encode_www_form_component(package)}/edits", {})
  eid = edit.fetch('id')
  begin
    unless listing.keys == [:language]
      client.api('PATCH', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}/listings/#{URI.encode_www_form_component(language)}", listing)
    end
    images.each do |type, files|
      next if files.empty?
      if replace_images
        begin
          client.api('DELETE', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}/listings/#{URI.encode_www_form_component(language)}/#{type}")
        rescue PlayClient::Error
          nil
        end
      end
      files.each do |file|
        bytes = File.binread(file)
        client.upload_media(
          "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}/listings/#{URI.encode_www_form_component(language)}/#{type}",
          bytes, content_type: 'image/png'
        )
        uploaded << { type: type, file: File.basename(file), sha256: Digest::SHA256.hexdigest(bytes) }
      end
    end
    if validate_only
      client.api('DELETE', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}")
      manifest[:status] = 'validated'
    else
      commit = client.api('POST', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}:commit", nil, timeout: 300)
      manifest[:commit_id] = commit['id']
    end
    manifest[:uploaded] = uploaded
    puts "uploaded_count=#{uploaded.length}"
  rescue StandardError
    begin
      client.api('DELETE', "/applications/#{URI.encode_www_form_component(package)}/edits/#{eid}")
    rescue StandardError
      nil
    end
    raise
  end
end
File.write(File.join(out_dir, 'play-store-listing-manifest.json'), JSON.pretty_generate(manifest) + "\n")
