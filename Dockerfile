# iVentoy in a container, with no privileged mode and no capabilities beyond
# NET_BIND_SERVICE (host networking) or none at all (own IP + sysctl).
#
# The image does NOT contain iVentoy. The entrypoint downloads the official
# release archive at first start, verifies its SHA-256 and runs it unmodified
# (iVentoy's EULA allows redistribution only of the original archive).

FROM ubuntu:24.04 AS shim
RUN apt-get update \
 && apt-get install -y --no-install-recommends gcc libc6-dev \
 && rm -rf /var/lib/apt/lists/*
COPY src/nosysmount.c /src/nosysmount.c
RUN gcc -O2 -Wall -Werror -shared -fPIC -o /src/nosysmount.so /src/nosysmount.c -ldl

FROM ubuntu:24.04

# Tested iVentoy version and the SHA-256 of its official archive
# (iventoy-<version>-linux-x86_64-free.tar.gz). Set by CI from IVENTOY_VERSION.
ARG IVENTOY_VERSION
ARG IVENTOY_SHA256
RUN test -n "$IVENTOY_VERSION" && test -n "$IVENTOY_SHA256"

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*

COPY --from=shim /src/nosysmount.so /usr/local/lib/nosysmount.so
COPY rootfs/ /
RUN chmod 0755 /usr/local/bin/iventoy-entrypoint

ENV IVENTOY_PINNED_VERSION=$IVENTOY_VERSION \
    IVENTOY_PINNED_SHA256=$IVENTOY_SHA256 \
    IVENTOY_VERSION="" \
    AUTO_START_PXE=true

LABEL org.opencontainers.image.title="iVentoy (unofficial container)" \
      org.opencontainers.image.description="Runs the official iVentoy PXE server without privileged mode; downloads and verifies the official release at first start. Not affiliated with iVentoy." \
      org.opencontainers.image.licenses="MIT" \
      io.iventoy.version=$IVENTOY_VERSION

VOLUME ["/config"]
# 67/udp DHCP, 69/udp TFTP, 4011/udp proxy DHCP, 26000 web UI, 16000 HTTP boot,
# 10809 NBD, 3260 iSCSI, 10445 SMB, 12049 NFS
EXPOSE 67/udp 69/udp 4011/udp 26000 16000 10809 3260 10445 12049

HEALTHCHECK --interval=60s --timeout=5s --start-period=90s --retries=3 \
  CMD curl -fsS -o /dev/null http://127.0.0.1:26000/ || exit 1

STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/iventoy-entrypoint"]
