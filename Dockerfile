# wimguardium: network installs of Windows with Secure Boot on, using only Microsoft's own signed
# boot files (no shim, no key enrollment on the device). Proxy DHCP (wimguardium-proxydhcp)
# and TFTP (dnsmasq) start the device's boot manager; WinPE then installs from an SMB share
# (Samba).
#
# The image contains no Windows files: the container downloads them from Microsoft at run
# time (or reads a stock Windows ISO you supply), and never modifies them.
#
# Build from the repository root: docker build -t wimguardium .

# The newest Ubuntu LTS: a new LTS is picked up by the weekly build, which publishes only once
# the tests pass on it. CI passes Amazon's mirror of Docker's official images here when Docker
# Hub refuses the pull.
ARG BASE=ubuntu:latest
FROM ${BASE}

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl aria2 procps iproute2 \
      dnsmasq-base samba \
      wimtools cabextract xmlstarlet openssl osslsigncode \
      p7zip-full jq rsync libwin-hivex-perl libhivex-bin \
 && rm -rf /var/lib/apt/lists/*
# Accounts: wimguardium (99:100, the default PUID:PGID) runs the builders and owns /config;
# pxe is the install share's login (a system account, clear of the usual host user IDs
# from 1000 up; no shell, no home).
RUN ! getent passwd 99 \
 && useradd -u 99 -g 100 -M -d /config -s /usr/sbin/nologin wimguardium \
 && useradd -r -M -s /usr/sbin/nologin pxe

# The services, the Windows, Intel driver and enrollment package builders, the served
# answer-file copy and the first-logon software stage.
COPY wimguardium/wimguardium-entrypoint wimguardium/wimguardium-stage wimguardium/wimguardium-watch wimguardium/wimguardium-proxydhcp /usr/local/bin/
COPY wimguardium/winmedia-build wimguardium/winject-build wimguardium/ppkg-build wimguardium/answerfile-build \
     wimguardium/software/wimguardium-software-args wimguardium/software/office-config-check /usr/local/bin/
COPY wimguardium/lib.sh /usr/local/lib/wimguardium/lib.sh
COPY wimguardium/ms-root-2011.pem /usr/local/share/winmedia/ms-root-2011.pem
COPY wimguardium/ppkg-template/ /usr/local/share/ppkg-template/
COPY wimguardium/software/wimguardium-software.ps1 wimguardium/software/wimguardium-software.json /usr/local/share/wimguardium/
RUN chmod 0755 /usr/local/bin/wimguardium-entrypoint /usr/local/bin/wimguardium-stage /usr/local/bin/wimguardium-watch /usr/local/bin/wimguardium-proxydhcp \
      /usr/local/bin/winmedia-build /usr/local/bin/winject-build /usr/local/bin/ppkg-build \
      /usr/local/bin/answerfile-build /usr/local/bin/wimguardium-software-args /usr/local/bin/office-config-check

ENV SERVER_IP="" \
    AUTO_INSTALL=menu \
    BOOT_MANAGER=2023 \
    FALLBACK_BOOT_MACS="" \
    AUTO_FALLBACK=false \
    PXE_LOG=summary \
    FALLBACK_EXPIRY_DAYS=30 \
    AUTO_UPDATE_SCHEDULE="" \
    PUID=99 \
    PGID=100 \
    AUTOUNATTEND_URL="" \
    WINDOWS_MEDIA=consumer \
    WINDOWS_LANG=en-us \
    PROVISIONING_PACKAGE=false \
    OEM_DRIVERS=business \
    CHIP_DRIVERS=false \
    RUNTIMES=supported

LABEL org.opencontainers.image.title="wimguardium" \
      org.opencontainers.image.description="Network installs of Windows with Secure Boot on, using Microsoft's own signed boot files: proxy DHCP + TFTP + SMB, from stock Windows files." \
      org.opencontainers.image.licenses="MIT"

VOLUME ["/config", "/iso"]
# 67/udp + 4011/udp proxy DHCP, 69/udp TFTP, 445/tcp SMB. Give the container its own
# address on the network (a macvlan or ipvlan network with a fixed IP).
EXPOSE 67/udp 69/udp 4011/udp 445/tcp

# Healthy once serving: proxy DHCP, dnsmasq and smbd all running (before the Windows files
# are ready there is nothing to serve, which also counts as healthy).
HEALTHCHECK --interval=60s --timeout=5s --start-period=120s --retries=3 \
  CMD [ ! -f /config/serve/dnsmasq.conf ] || { pgrep -x dnsmasq >/dev/null && pgrep -x smbd >/dev/null && pgrep -f /usr/local/bin/wimguardium-proxydhcp >/dev/null; } || exit 1

STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/wimguardium-entrypoint"]
