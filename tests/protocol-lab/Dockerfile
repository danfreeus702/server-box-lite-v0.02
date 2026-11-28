FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        dbus-x11 \
        openbox \
        openssh-server \
        tigervnc-standalone-server \
        xorgxrdp \
        xrdp \
        xterm \
    && rm -rf /var/lib/apt/lists/*

COPY entrypoint.sh /usr/local/bin/sbl-protocol-lab
RUN chmod 0755 /usr/local/bin/sbl-protocol-lab \
    && useradd --create-home --shell /bin/bash sbltest \
    && adduser xrdp ssl-cert

EXPOSE 22 3389 5900
ENTRYPOINT ["/usr/local/bin/sbl-protocol-lab"]
