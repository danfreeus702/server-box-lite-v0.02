#!/bin/sh
set -eu

: "${LAB_PASSWORD:?LAB_PASSWORD must be set}"

if [ ! -s /run/secrets/authorized_keys ]; then
    echo "Missing SSH authorized_keys file" >&2
    exit 1
fi

install -d -o sbltest -g sbltest -m 0700 /home/sbltest/.ssh /home/sbltest/.vnc
install -o sbltest -g sbltest -m 0600 /run/secrets/authorized_keys \
    /home/sbltest/.ssh/authorized_keys
printf 'sbltest:%s\n' "$LAB_PASSWORD" | chpasswd
printf 'exec openbox-session\n' > /home/sbltest/.xsession
chown sbltest:sbltest /home/sbltest/.xsession
chmod 0700 /home/sbltest/.xsession

printf '%s\n' "$LAB_PASSWORD" | vncpasswd -f > /home/sbltest/.vnc/passwd
chown sbltest:sbltest /home/sbltest/.vnc/passwd
chmod 0600 /home/sbltest/.vnc/passwd

install -d -m 0755 /run/sshd /var/run/xrdp
ssh-keygen -A

/usr/sbin/xrdp-sesman
/usr/sbin/xrdp

su -s /bin/sh sbltest -c \
    'Xtigervnc :1 -geometry 800x600 -depth 16 -SecurityTypes VncAuth -PasswordFile /home/sbltest/.vnc/passwd -localhost no -rfbport 5900 -AlwaysShared -desktop SBL-Test' &
su -s /bin/sh sbltest -c 'DISPLAY=:1 dbus-run-session -- openbox-session' &

exec /usr/sbin/sshd -D -e
