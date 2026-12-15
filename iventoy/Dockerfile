# iVentoy in a container, with no privileged mode and no capabilities beyond
# NET_BIND_SERVICE (host networking) or none at all (own IP + sysctl).
#
# The image does NOT contain iVentoy. The entrypoint downloads the official
# release archive at first start, verifies its SHA-256 and runs it unmodified
# (iVentoy's EULA allows redistribution only of the original archive).
#
# Build from the repository root: docker build -f iventoy/Dockerfile -t iventoy .

FROM ubuntu:24.04 AS shim
RUN apt-get update \
 && apt-get install -y --no-install-recommends gcc libc6-dev \
 && rm -rf /var/lib/apt/lists/*
COPY iventoy/nosysmount.c /src/nosysmount.c
RUN gcc -O2 -Wall -Werror -shared -fPIC -o /src/nosysmount.so /src/nosysmount.c -ldl

FROM ubuntu:24.04

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl procps \
      wimtools cabextract xmlstarlet xorriso genisoimage openssl \
      p7zip-full zip jq \
 && rm -rf /var/lib/apt/lists/*

COPY --from=shim /src/nosysmount.so /usr/local/lib/nosysmount.so
# iVentoy-specific: start-up/supervision and iVentoy's web-API settings.
COPY iventoy/iventoy-entrypoint iventoy/iventoy-config /usr/local/bin/
# Shared with any other image in this repo (see shared/):
# - Windows-ISO builder (beta), plus the pinned Microsoft Root CA 2011 it uses to verify
#   the dynamic Windows Update catalog
# - injection-archive builder (beta): Intel VMD/RST driver + your content -> WinPE .zip
# - enrollment-package builder (beta): a current enroll.ppkg (bulk Entra join) from a
#   byte-exact Windows Configuration Designer template
# - the served answer-file copy (pe.cmd guard, firmware-installer block, first-logon step)
# - the first-logon software stage (drivers, runtimes, your software)
COPY shared/winiso-build shared/winject-build shared/ppkg-build shared/answerfile-build \
     shared/software/iventoy-software-args shared/software/office-config-check /usr/local/bin/
COPY shared/ms-root-2011.pem /usr/local/share/winiso/ms-root-2011.pem
COPY shared/ppkg-template/ /usr/local/share/ppkg-template/
COPY shared/software/iventoy-software.ps1 shared/software/iventoy-software.json /usr/local/share/iventoy-docker/
RUN chmod 0755 /usr/local/bin/iventoy-entrypoint /usr/local/bin/iventoy-config \
      /usr/local/bin/winiso-build /usr/local/bin/winject-build /usr/local/bin/ppkg-build \
      /usr/local/bin/answerfile-build /usr/local/bin/iventoy-software-args /usr/local/bin/office-config-check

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
