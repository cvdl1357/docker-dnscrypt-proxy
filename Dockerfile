# Trigger rebuild to clear OS/Go CVEs

######################################################################
# Stage 1: Build static binary using official Go toolchain
FROM golang:alpine AS builder

RUN apk add --no-cache git

# Clone upstream repository
RUN git clone --depth 1 https://github.com/DNSCrypt/dnscrypt-proxy.git /src/dnscrypt-proxy
WORKDIR /src/dnscrypt-proxy/dnscrypt-proxy

# Build using upstream's verified vendor dependencies
RUN CGO_ENABLED=0 go build -ldflags="-s -w" -o /go/bin/dnscrypt-proxy

######################################################################
# Stage 2: Stage runtime dependencies from DHI Alpine 3.24 dev image
FROM dhi.io/alpine-base:3.24-dev AS packager

USER 0:0

RUN apk update && apk upgrade --no-cache && \
    apk add --no-cache \
        ca-certificates \
        gettext-envsubst \
        openssl \
        python3

RUN mkdir -p /rootfs/usr/bin /rootfs/usr/lib /rootfs/usr/sbin /rootfs/etc /rootfs/usr/share /rootfs/usr/local/share/ca-certificates && \
    # Copy envsubst, openssl, and python3 binaries + stdlib
    cp /usr/bin/envsubst /rootfs/usr/bin/envsubst && \
    cp /usr/bin/openssl /rootfs/usr/bin/openssl && \
    cp -a /usr/bin/python3* /rootfs/usr/bin/ && \
    cp -a /usr/lib/python3* /rootfs/usr/lib/ && \
    # Provide POSIX c_rehash wrapper using openssl rehash (avoids Perl dependency)
    printf '#!/bin/sh\nexec /usr/bin/openssl rehash "$@"\n' > /rootfs/usr/bin/c_rehash && \
    chmod 755 /rootfs/usr/bin/c_rehash && \
    # Copy update-ca-certificates support files for custom mounted Root CAs
    cp /usr/sbin/update-ca-certificates /rootfs/usr/sbin/update-ca-certificates && \
    cp -a /etc/ca-certificates* /rootfs/etc/ && \
    cp -a /usr/share/ca-certificates /rootfs/usr/share/ && \
    # Copy all shared libraries from /usr/lib (excluding apk-tools libs from the -dev base)
    for lib in /usr/lib/lib*.so*; do \
        case "$(basename "$lib")" in \
            libapk*) ;; \
            *) [ -e "$lib" ] && cp -a "$lib" /rootfs/usr/lib/ ;; \
        esac; \
    done && \
    # Fail the build immediately if critical shared libraries were not staged
    ls /rootfs/usr/lib/libpython3*.so* /rootfs/usr/lib/libintl.so* /rootfs/usr/lib/libcrypto.so*

######################################################################
# Stage 3: Minimal Docker Hardened Image runtime (no apk)
FROM dhi.io/alpine-base:3.24

USER 0:0

COPY --from=packager /rootfs /
COPY --from=builder /go/bin/dnscrypt-proxy /usr/bin/dnscrypt-proxy

WORKDIR /etc/dnscrypt-proxy

COPY dnscrypt-proxy.toml.template /etc/dnscrypt-proxy/dnscrypt-proxy.toml.template
COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint.sh

EXPOSE 5053/tcp 5053/udp
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
