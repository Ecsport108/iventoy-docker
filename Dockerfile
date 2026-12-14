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

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl procps \
      wimtools cabextract xmlstarlet xorriso genisoimage openssl \
      p7zip-full zip jq \
 && rm -rf /var/lib/apt/lists/*

COPY --from=shim /src/nosysmount.so /usr/local/lib/nosysmount.so
COPY rootfs/ /
# Optional Windows-ISO builder (beta): the reconstruction script plus the pinned
# Microsoft Root CA 2011 it uses to verify the dynamic Windows Update catalog.
COPY iso-builder/winiso-build /usr/local/bin/winiso-build
COPY iso-builder/ms-root-2011.pem /usr/local/share/winiso/ms-root-2011.pem
# Optional injection-archive builder (beta): auto-pulls the Intel VMD/RST driver and
# merges your injection content into a WinPE injection .zip.
COPY iso-builder/winject-build /usr/local/bin/winject-build
# Optional enrollment-package builder (beta): keeps a current enroll.ppkg (bulk Entra
# join) built from a byte-exact Windows Configuration Designer template.
COPY iso-builder/ppkg-build /usr/local/bin/ppkg-build
COPY iso-builder/ppkg-template/ /usr/local/share/ppkg-template/
# Applies the container-managed iVentoy settings (bindings, menu/auto) via its web API.
COPY iso-builder/iventoy-config /usr/local/bin/iventoy-config
RUN chmod 0755 /usr/local/bin/iventoy-entrypoint /usr/local/bin/iventoy-software-args /usr/local/bin/winiso-build /usr/local/bin/winject-build /usr/local/bin/ppkg-build /usr/local/bin/iventoy-config

ENV IVENTOY_VERSION="" \
    AUTO_START_PXE=true \
    AUTO_UPDATE_SCHEDULE="" \
    IVENTOY_WEBUI_PASSWORD="" \
    AUTO_INSTALL=menu \
    AUTOUNATTEND_URL="" \
    AUTOUNATTEND_AUTO_UPDATE=true \
    WINDOWS_ISO=false \
    WINDOWS_ISO_AUTO_UPDATE=true \
    WINDOWS_ISO_LANG=en-us \
    WINDOWS_ISO_EDITION=Pro \
    RST_DRIVERS=false \
    RST_DRIVERS_AUTO_UPDATE=true \
    PROVISIONING_PACKAGE=false \
    WINDOWS_UPDATE_DRIVERS=false \
    OEM_DRIVERS=false \
    CHIP_DRIVERS=false \
    BLOCK_FIRMWARE_INSTALLERS=false \
    RUNTIMES=false

LABEL org.opencontainers.image.title="iVentoy (unofficial container)" \
      org.opencontainers.image.description="Orchestrates the official iVentoy PXE server without privileged mode; downloads and verifies the latest official release at start. Not affiliated with iVentoy." \
      org.opencontainers.image.licenses="MIT"

VOLUME ["/config"]
# 67/udp DHCP, 69/udp TFTP, 4011/udp proxy DHCP, 26000 web UI, 16000 HTTP boot,
# 10809 NBD, 3260 iSCSI, 10445 SMB, 12049 NFS
EXPOSE 67/udp 69/udp 4011/udp 26000 16000 10809 3260 10445 12049

HEALTHCHECK --interval=60s --timeout=5s --start-period=90s --retries=3 \
  CMD curl -fsS -o /dev/null http://127.0.0.1:26000/ || exit 1

STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/iventoy-entrypoint"]
