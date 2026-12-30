# frozen_string_literal: true

# Minimal Google Play Android Publisher v3 client (stdlib only).
require 'base64'
require 'json'
require 'net/http'
require 'openssl'
require 'uri'

module PlayClient
  API_ROOT = 'https://androidpublisher.googleapis.com/androidpublisher/v3'
  UPLOAD_ROOT = 'https://androidpublisher.googleapis.com/upload/androidpublisher/v3'

  class Error < StandardError; end

  class Client
    def initialize(key_path)
      @key = JSON.parse(File.read(key_path))
      @token = fetch_token
    end

    def token
      @token
    end

    def api(method, path, body = nil, timeout: 120)
      uri = URI("#{API_ROOT}#{path}")
      request = build_request(method, uri, body)
      perform(request, timeout: timeout)
    end

    def upload_media(path, bytes, content_type: 'application/octet-stream', timeout: 1800)
      uri = URI("#{UPLOAD_ROOT}#{path}?uploadType=media")
      request = Net::HTTP::Post.new(uri)
      request['Authorization'] = "Bearer #{@token}"
      request['Content-Type'] = content_type
      request.body = bytes
      perform(request, timeout: timeout)
    end

    def upload_resumable(init_path, file_path, content_type: 'application/octet-stream', timeout: 1800)
      size = File.size(file_path)
      uri = URI("#{UPLOAD_ROOT}#{init_path}?uploadType=resumable")
      init = Net::HTTP::Post.new(uri)
      init['Authorization'] = "Bearer #{@token}"
      init['Content-Type'] = 'application/json; charset=UTF-8'
      init['X-Upload-Content-Type'] = content_type
      init['X-Upload-Content-Length'] = size.to_s
      init.body = '{}'
      response = perform_raw(init, timeout: timeout)
      location = response['location']
      raise Error, 'Play upload init did not return Location header' if location.nil? || location.empty?

      put_uri = URI(location)
      put = Net::HTTP::Put.new(put_uri)
      put['Authorization'] = "Bearer #{@token}"
      put['Content-Type'] = content_type
      put['Content-Length'] = size.to_s
      File.open(file_path, 'rb') { |file| put.body_stream = file; perform(put, timeout: timeout) }
    end

    private

    def b64url(data)
      Base64.urlsafe_encode64(data, padding: false)
    end

    def fetch_token
      token_uri = URI(@key.fetch('token_uri'))
      now = Time.now.to_i
      header = { alg: 'RS256', typ: 'JWT' }
      claim = {
        iss: @key.fetch('client_email'),
        scope: 'https://www.googleapis.com/auth/androidpublisher',
        aud: @key.fetch('token_uri'),
        iat: now,
        exp: now + 3600
      }
      signing_input = "#{b64url(JSON.generate(header))}.#{b64url(JSON.generate(claim))}"
      signature = OpenSSL::PKey::RSA.new(@key.fetch('private_key')).sign(
        OpenSSL::Digest::SHA256.new, signing_input
      )
      jwt = "#{signing_input}.#{b64url(signature)}"
      response = Net::HTTP.post_form(
        token_uri,
        'grant_type' => 'urn:ietf:params:oauth:grant-type:jwt-bearer',
        'assertion' => jwt
      )
      unless response.code == '200'
        raise Error, "Play token request failed HTTP #{response.code}: #{response.body.to_s[0, 500]}"
      end
      JSON.parse(response.body).fetch('access_token')
    end

    def build_request(method, uri, body)
      klass = { 'GET' => Net::HTTP::Get, 'POST' => Net::HTTP::Post, 'PUT' => Net::HTTP::Put,
                'PATCH' => Net::HTTP::Patch, 'DELETE' => Net::HTTP::Delete }.fetch(method)
      request = klass.new(uri)
      request['Authorization'] = "Bearer #{@token}"
      if body
        request['Content-Type'] = 'application/json'
        request.body = JSON.generate(body)
      end
      request
    end

    def perform_raw(request, timeout: 120)
      uri = request.uri
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true,
                                 open_timeout: 30, read_timeout: timeout) { |http| http.request(request) }
      code = response.code.to_i
      unless (200..299).cover?(code)
        raise Error, "#{request.method} #{uri.path} failed HTTP #{code}: #{response.body.to_s[0, 800]}"
      end
      response
    end

    def perform(request, timeout: 120)
      response = perform_raw(request, timeout: timeout)
      raw = response.body.to_s
      raw.empty? ? {} : JSON.parse(raw)
    end
  end

  def self.write_service_key(service_json, path)
    if service_json.include?('{')
      File.write(path, service_json)
    else
      File.binwrite(path, Base64.decode64(service_json))
    end
    File.chmod(0o600, path)
  end
end
