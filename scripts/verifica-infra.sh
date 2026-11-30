uptime -s
systemctl is-active bind9 isc-dhcp-server apache2 ssh smbd netfilter-persistent
iptables -t nat -D POSTROUTING
sysctl net.ipv4.ip_forward
ip -br a
