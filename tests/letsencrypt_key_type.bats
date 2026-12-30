#!/usr/bin/env bats

load 'test_helper'

setup() {
  APP="$(new_app_name)"
  DOMAIN="${APP}.${TEST_DOMAIN_BASE}"
  create_app "$APP"
  set_domain "$APP" "$DOMAIN"
  register_a_record "$DOMAIN"
}

teardown() {
  clear_a_record "$DOMAIN"
  dokku letsencrypt:set --global key-type "" >/dev/null 2>&1 || true
  cleanup_app "$APP"
}

cert_text() {
  $SUDO openssl x509 -in "$(cert_path_for "$1")" -noout -text
}

@test "key-type defaults to ec384" {
  run dokku letsencrypt:report "$APP" --letsencrypt-computed-key-type
  [ "$status" -eq 0 ]
  [ "$output" = "ec384" ]
}

@test "key-type falls back from app to global to the ec384 default" {
  dokku letsencrypt:set --global key-type ec256
  run dokku letsencrypt:report "$APP" --letsencrypt-computed-key-type
  [ "$output" = "ec256" ]

  dokku letsencrypt:set "$APP" key-type rsa2048
  run dokku letsencrypt:report "$APP" --letsencrypt-computed-key-type
  [ "$output" = "rsa2048" ]
  run dokku letsencrypt:report "$APP" --letsencrypt-key-type
  [ "$output" = "rsa2048" ]

  dokku letsencrypt:set "$APP" key-type ""
  dokku letsencrypt:set --global key-type ""
  run dokku letsencrypt:report "$APP" --letsencrypt-computed-key-type
  [ "$output" = "ec384" ]
}

@test "certificates use a P-384 key by default" {
  run dokku letsencrypt:enable "$APP"
  [ "$status" -eq 0 ]

  cert_text "$APP" | grep -qE 'secp384r1|P-384' || {
    echo "expected a P-384 key; got: $(cert_text "$APP" | grep -A3 'Public Key Algorithm')" >&2
    return 1
  }
}

@test "setting key-type issues a certificate with that key type in a new hash directory" {
  dokku letsencrypt:enable "$APP"
  baseline_hash="$(basename "$(current_config_dir "$APP")")"

  dokku letsencrypt:set "$APP" key-type rsa2048
  run dokku letsencrypt:enable "$APP"
  [ "$status" -eq 0 ]

  new_hash="$(basename "$(current_config_dir "$APP")")"
  [ "$baseline_hash" != "$new_hash" ]
  cert_text "$APP" | grep -q 'rsaEncryption'
}
