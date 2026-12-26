#!/usr/bin/env ruby
# frozen_string_literal: true

# Read-only Google Play versionCode existence check.
# Usage: check.rb PACKAGE_NAME VERSION_CODE SERVICE_ACCOUNT_JSON
# Prints exists=true / exists=false; exits non-zero on API errors.

require 'base64'
require 'json'
require 'net/http'
require 'openssl'
require 'uri'

package, version_code, key_path = ARGV
abort 'usage: check.rb PACKAGE_NAME VERSION_CODE SERVICE_ACCOUNT_JSON' if
  package.nil? || package.empty? || version_code.nil? || version_code.empty? || key_path.nil? || key_path.empty?
abort 'invalid version code' unless version_code.match?(/\A[0-9]+\z/)

key = JSON.parse(File.read(key_path))

def b64url(data)
  Base64.urlsafe_encode64(data, padding: false)
end

token_uri = URI(key.fetch('token_uri'))
now = Time.now.to_i
header = { alg: 'RS256', typ: 'JWT' }
claim = {
  iss: key.fetch('client_email'),
  scope: 'https://www.googleapis.com/auth/androidpublisher',
  aud: key.fetch('token_uri'),
  iat: now,
  exp: now + 3600
}
signing_input = "#{b64url(JSON.generate(header))}.#{b64url(JSON.generate(claim))}"
signature = OpenSSL::PKey::RSA.new(key.fetch('private_key')).sign(OpenSSL::Digest::SHA256.new, signing_input)
jwt = "#{signing_input}.#{b64url(signature)}"

token_response = Net::HTTP.post_form(
  token_uri,
  'grant_type' => 'urn:ietf:params:oauth:grant-type:jwt-bearer',
  'assertion' => jwt
)
unless token_response.code == '200'
  warn "Play token request failed HTTP #{token_response.code}"
  exit 1
end
token = JSON.parse(token_response.body).fetch('access_token')

uri = URI(
  "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/" \
  "#{URI.encode_www_form_component(package)}/generatedApks/#{version_code}"
)
request = Net::HTTP::Get.new(uri)
request['Authorization'] = "Bearer #{token}"
response = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }

case response.code
when '200'
  puts 'exists=true'
when '404'
  puts 'exists=false'
else
  warn "Play version check failed HTTP #{response.code}: #{response.body.to_s[0, 500]}"
  exit 1
end
