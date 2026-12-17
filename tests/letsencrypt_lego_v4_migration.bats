#!/usr/bin/env bats

load 'test_helper'

LEGO_V4_IMAGE="letest-lego-v4:latest"
BACKUPS_DIR="/var/lib/dokku/data/letsencrypt/--global/backups"
EXEC_PATH="/usr/local/bin/challtestsrv-dns.sh"

issue_with_lego_v4() {
  local config_dir hash host_config_dir host_accounts_dir docker_user

  config_dir="$(current_config_dir "$APP")"
  hash="$(basename "$config_dir")"
  host_config_dir="${DOKKU_HOST_ROOT:-/home/dokku}/${APP}/letsencrypt/certs/${hash}"
  host_accounts_dir="${DOKKU_LIB_HOST_ROOT:-/var/lib/dokku}/data/letsencrypt/--global/accounts"
  docker_user="$(id -u dokku):$(id -g dokku)"

  # drop everything lego v5 wrote for this app and its dedicated account
  $SUDO rm -rf "$config_dir/certificates" "$config_dir/.lego-v5" "$ACCOUNT_DIR"

  $SUDO docker run --rm \
    --user "$docker_user" \
    --env-file "$config_dir/docker.env" \
    -v "$host_config_dir:/certs" \
    -v "$host_accounts_dir:/certs/accounts" \
    "$LEGO_V4_IMAGE" \
    --dns exec --pem --accept-tos --cert.timeout 30 --path /certs \
    --server "$SERVER" --email "$EMAIL" \
    --dns.resolvers=172.17.0.1:8053 --dns.propagation-wait=1s \
    --domains "$DOMAIN" run

  # what fn-letsencrypt-symlink-certs did in plugin 0.25.x
  dokku certs:add "$APP" "$config_dir/certificates/${DOMAIN}.pem" "$config_dir/certificates/${DOMAIN}.key"
  $SUDO cp "$config_dir/certificates/${DOMAIN}.crt" "/home/dokku/${APP}/tls/server.letsencrypt.crt"
  $SUDO cp "$config_dir/certificates/${DOMAIN}.crt" "/home/dokku/${APP}/tls/server.crt"
}

setup() {
  APP="$(new_app_name)"
  DOMAIN="${APP}.${TEST_DOMAIN_BASE}"
  # a dedicated account keeps this test away from the suite's shared account
  EMAIL="${APP}@${TEST_DOMAIN_BASE}"
  create_app "$APP"
  set_domain "$APP" "$DOMAIN"
  dokku letsencrypt:set "$APP" email "$EMAIL"
  dokku letsencrypt:set "$APP" graceperiod 60
  dokku letsencrypt:set "$APP" dns-provider exec
  dokku letsencrypt:set "$APP" dns-provider-EXEC_PATH "$EXEC_PATH"
  SERVER="$(dokku letsencrypt:report "$APP" --letsencrypt-computed-server)"
  ACCOUNT_DIR="$(shared_account_dir_for "$SERVER" "$EMAIL")"

  dokku letsencrypt:enable "$APP"
  issue_with_lego_v4

  $SUDO test -f "$ACCOUNT_DIR/keys/${EMAIL}.key"
  KEY_BEFORE="$($SUDO sha256sum "$ACCOUNT_DIR/keys/${EMAIL}.key" | awk '{print $1}')"
  HASH_BEFORE="$(basename "$(current_config_dir "$APP")")"
  run dokku letsencrypt:active "$APP"
  [ "$output" = "true" ]
}

teardown() {
  cleanup_app "$APP"
  # the per-app account would otherwise outlive the test in the shared accounts dir
  $SUDO rm -rf "$ACCOUNT_DIR"
}

assert_account_migrated() {
  $SUDO test ! -d "$ACCOUNT_DIR/keys"
  $SUDO test -f "$ACCOUNT_DIR/${EMAIL}.key"
  key_after="$($SUDO sha256sum "$ACCOUNT_DIR/${EMAIL}.key" | awk '{print $1}')"
  [ "$KEY_BEFORE" = "$key_after" ]
}

@test "a still-valid lego v4 certificate is left alone" {
  run dokku letsencrypt:enable "$APP"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qi "still valid"
  [ "$(basename "$(current_config_dir "$APP")")" = "$HASH_BEFORE" ]
  $SUDO test -d "$ACCOUNT_DIR/keys"
}

@test "lego v5 is not run against storage that is still in the lego v4 layout" {
  run dokku letsencrypt:enable "$APP" --force
  [ "$status" -ne 0 ]
  echo "$output" | grep -qF "still in the lego v4 layout"

  # refused before nginx was touched, and nothing was rewritten
  $SUDO test ! -f "/home/dokku/${APP}/nginx.conf.d/letsencrypt.conf"
  $SUDO test -d "$ACCOUNT_DIR/keys"

  run dokku letsencrypt:revoke "$APP"
  [ "$status" -ne 0 ]
  echo "$output" | grep -qF "still in the lego v4 layout"
}

@test "plugin install migrates lego v4 storage, which lego v5 then reuses" {
  # lego v4 issued with its own ec256 default
  $SUDO openssl x509 -in "$(cert_path_for "$APP")" -noout -text | grep -qE 'prime256v1|P-256'

  run $SUDO dokku plugin:install
  [ "$status" -eq 0 ]

  assert_account_migrated
  $SUDO test -f "$(current_config_dir "$APP")/.lego-v5"
  $SUDO ls "$BACKUPS_DIR" | grep -q "^lego-v4-shared-accounts-"
  $SUDO ls "$BACKUPS_DIR" | grep -q "^lego-v4-${APP}-${HASH_BEFORE}-"

  run dokku letsencrypt:enable "$APP" --force
  [ "$status" -eq 0 ]
  echo "$output" | grep -qi "Certificate retrieved successfully"

  # same account key and config directory; the renewal uses the new default key type
  assert_account_migrated
  [ "$(basename "$(current_config_dir "$APP")")" = "$HASH_BEFORE" ]
  $SUDO openssl x509 -in "$(cert_path_for "$APP")" -noout -text | grep -qE 'secp384r1|P-384'

  run dokku letsencrypt:revoke "$APP"
  [ "$status" -eq 0 ]
  run dokku letsencrypt:active "$APP"
  [ "$output" = "false" ]
}

@test "a lego v4 image tag is refused with an explanation" {
  printf 'export LETSENCRYPT_IMAGE_VERSION=v4.35.2\n' \
    | $SUDO tee /home/dokku/.dokkurc/zz-letsencrypt-lego-v4 >/dev/null
  run dokku letsencrypt:enable "$APP" --force
  $SUDO rm -f /home/dokku/.dokkurc/zz-letsencrypt-lego-v4

  [ "$status" -ne 0 ]
  echo "$output" | grep -qF "requires lego v5 or newer"
  # nothing was migrated
  $SUDO test -d "$ACCOUNT_DIR/keys"
}
