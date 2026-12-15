# lego v4 test image, used only to check the v4 -> v5 storage migration.
# Built with tests/lego as its context (see the Makefile) and intentionally
# left out of dependabot so it stays on the last v4 release.
FROM goacme/lego:v4.35.2

RUN apk add --no-cache curl bash

COPY pebble.minica.pem /etc/letest/pebble.minica.pem
COPY challtestsrv-dns.sh /usr/local/bin/challtestsrv-dns.sh

ENV LEGO_CA_CERTIFICATES=/etc/letest/pebble.minica.pem
