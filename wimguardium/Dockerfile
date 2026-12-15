# wimguardium: network installs of Windows with Secure Boot on, using only Microsoft's own signed
# boot files (no shim, no key enrollment on the device). Proxy DHCP (wimguardium-proxydhcp) and TFTP (dnsmasq) start
# the device's boot manager; WinPE then installs from an SMB share (Samba).
#
# The image contains no Windows files: they are read from a stock Windows ISO you supply
# (or that the optional builder downloads from Microsoft), and the ISO is never modified.
#
# Build from the repository root: docker build -f wimguardium/Dockerfile -t wimguardium .

FROM ubuntu:24.04

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl procps iproute2 \
      dnsmasq-base samba \
      wimtools cabextract xmlstarlet xorriso genisoimage openssl osslsigncode \
      p7zip-full zip unzip jq rsync libwin-hivex-perl libhivex-bin \
 && rm -rf /var/lib/apt/lists/*
# Accounts: wimguardium (99:100, Unraid's nobody:users) runs the builders and owns /config;
# pxe is the install share's login (no shell, no home).
RUN ! getent passwd 99 \
 && useradd -u 99 -g 100 -M -d /config -s /usr/sbin/nologin wimguardium \
 && useradd -M -s /usr/sbin/nologin pxe

COPY wimguardium/wimguardium-entrypoint wimguardium/wimguardium-stage wimguardium/wimguardium-watch wimguardium/wimguardium-proxydhcp /usr/local/bin/
# From shared/: the Windows ISO, injection and enrollment
# package builders, the served answer-file copy and the first-logon software stage.
COPY shared/winiso-build shared/winject-build shared/ppkg-build shared/answerfile-build \
     shared/software/wimguardium-software-args shared/software/office-config-check /usr/local/bin/
COPY shared/ms-root-2011.pem /usr/local/share/winiso/ms-root-2011.pem
COPY shared/ppkg-template/ /usr/local/share/ppkg-template/
COPY shared/software/wimguardium-software.ps1 shared/software/wimguardium-software.json /usr/local/share/wimguardium/
RUN chmod 0755 /usr/local/bin/wimguardium-entrypoint /usr/local/bin/wimguardium-stage /usr/local/bin/wimguardium-watch /usr/local/bin/wimguardium-proxydhcp \
      /usr/local/bin/winiso-build /usr/local/bin/winject-build /usr/local/bin/ppkg-build \
      /usr/local/bin/answerfile-build /usr/local/bin/wimguardium-software-args /usr/local/bin/office-config-check

ENV SERVER_IP="" \
    AUTO_INSTALL=menu \
    BOOT_MANAGER=2023 \
    FALLBACK_BOOT_MACS="" \
    AUTO_FALLBACK=false \
    PXE_LOG=summary \
    FALLBACK_EXPIRY_DAYS=30 \
    AUTO_UPDATE_SCHEDULE="" \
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

LABEL org.opencontainers.image.title="wimguardium" \
      org.opencontainers.image.description="Network installs of Windows with Secure Boot on, using Microsoft's own signed boot files: proxy DHCP + TFTP + SMB, from a stock Windows ISO." \
      org.opencontainers.image.licenses="MIT"

VOLUME ["/config", "/iso"]
# 67/udp + 4011/udp proxy DHCP, 69/udp TFTP, 445/tcp SMB. Give the container its own
# address on the network (Unraid: Custom br0 with a fixed IP).
EXPOSE 67/udp 69/udp 4011/udp 445/tcp

# Healthy once serving: proxy DHCP, dnsmasq and smbd all running (before the first ISO is ready there
# is nothing to serve, which also counts as healthy).
HEALTHCHECK --interval=60s --timeout=5s --start-period=120s --retries=3 \
  CMD [ ! -f /config/serve/dnsmasq.conf ] || { pgrep -x dnsmasq >/dev/null && pgrep -x smbd >/dev/null && pgrep -f /usr/local/bin/wimguardium-proxydhcp >/dev/null; } || exit 1

STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/wimguardium-entrypoint"]
