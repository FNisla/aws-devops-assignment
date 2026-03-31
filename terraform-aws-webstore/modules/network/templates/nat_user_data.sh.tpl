#!/bin/bash
set -e

# Enable IP forwarding (kernel level)
echo "net.ipv4.ip_forward = 1" > /etc/sysctl.d/99-nat.conf
sysctl -p /etc/sysctl.d/99-nat.conf

# Install iptables compatibility layer for Amazon Linux 2023
dnf install -y iptables-nft

# Detect the default outbound interface (ens5 on AL2023, not eth0)
DEFAULT_IFACE=$(ip route | awk '/^default/ {print $5}' | head -1)
echo "NAT interface: $DEFAULT_IFACE"

# Masquerade outbound traffic from VPC through this instance
iptables -t nat -A POSTROUTING -o "$DEFAULT_IFACE" -j MASQUERADE

# Persist the interface name and NAT rules across reboots via systemd unit
cat > /usr/local/bin/setup-nat.sh << NATSCRIPT
#!/bin/bash
DEFAULT_IFACE=\$(ip route | awk '/^default/ {print \$5}' | head -1)
/sbin/iptables -t nat -A POSTROUTING -o "\$DEFAULT_IFACE" -j MASQUERADE
NATSCRIPT
chmod +x /usr/local/bin/setup-nat.sh

cat > /etc/systemd/system/nat-routing.service << 'UNIT'
[Unit]
Description=NAT IP masquerade rules
After=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/setup-nat.sh

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable nat-routing
