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
  cleanup_app "$APP"
}

@test "lego-args is appended to the lego command line" {
  dokku letsencrypt:set "$APP" lego-args "--cert.timeout=45"
  run dokku letsencrypt:enable "$APP"
  [ "$status" -eq 0 ]

  current="$(current_config_dir "$APP")"
  $SUDO test -f "$current/config"
  $SUDO grep -qF -- "--cert.timeout=45" "$current/config"
}

@test "changing lego-args changes the config hash" {
  dokku letsencrypt:enable "$APP"
  baseline_hash="$(basename "$(current_config_dir "$APP")")"

  dokku letsencrypt:set "$APP" lego-args "--cert.timeout=45"
  dokku letsencrypt:enable "$APP"
  new_hash="$(basename "$(current_config_dir "$APP")")"

  [ "$baseline_hash" != "$new_hash" ]
}

@test "lego v4 flag names in lego-args are translated for lego v5" {
  dokku letsencrypt:set "$APP" lego-args "--days=30 --dynamic"
  run dokku letsencrypt:enable "$APP"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qF -- "'--days' was renamed to '--renew-days'"
  echo "$output" | grep -qF -- "'--dynamic' no longer exists"

  # the stored settings, and so the config hash, keep the original spelling
  current="$(current_config_dir "$APP")"
  $SUDO grep -qF -- "--days=30 --dynamic" "$current/config"
}
