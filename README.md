# G07RC2: Infraestrutura de rede integrada

Trabalho de Redes de Computadores 2 (IFSul, Campus Passo Fundo, Bacharelado em Ciência da Computação).
Organização fictícia com o domínio `g07rc2.com.br`: roteamento/NAT, DHCP, DNS, SSH, Apache (HTTPS), Samba e e-mail (SMTP/IMAP com TLS).

**Integrante:** (nome)

---

## 1. Topologia e plano de endereçamento

Diagrama: `docs/topologia.png`.

| Máquina | Hostname | Sistema | Interface | Endereço |
|---|---|---|---|---|
| SRV-INFRA | `servidor1` | Debian 12 | `enp0s3` (externa, NAT do VirtualBox) | `10.0.2.15` (via DHCP do VirtualBox) |
| | | | `enp0s8` (interna) | `172.16.0.1/16` fixo |
| SRV-MAIL | `srv-mail` | Debian 13 | `enp0s3` (interna) | `172.16.0.2/16` fixo |
| CLI-01 | `cliente` | Debian 11 | `enp0s3` (interna) | DHCP, reserva `172.16.0.150` |

| Item | Valor |
|---|---|
| Rede interna (Classe B) | `172.16.0.0/16` (máscara `255.255.0.0`) |
| Gateway e DNS entregues por DHCP | `172.16.0.1` |
| Domínio / domínio de busca | `g07rc2.com.br` |
| Faixa DHCP dinâmica | `172.16.0.100` a `172.16.0.149` |
| Reserva por MAC | `172.16.0.150` para o CLI-01 |

Nomes no DNS: `www` e `intranet` apontam para `172.16.0.1`; `mail` aponta para `172.16.0.2`; MX do domínio com prioridade 10 para `mail.g07rc2.com.br`.

---

## 2. Pré-requisitos

- VirtualBox com 3 VMs Debian.
- SRV-INFRA: adaptador 1 em NAT (`enp0s3`) e adaptador 2 em **Rede Interna** (`enp0s8`).
- SRV-MAIL e CLI-01: adaptador em **Rede Interna**, com o **mesmo nome** da rede do SRV-INFRA.
- Conta comum `aluno` nas três máquinas. Os comandos administrativos abaixo rodam como root.
- **Este repositório não contém senhas nem chaves privadas.** As senhas (conta `aluno`, Samba, intranet, contas de e-mail) são definidas por quem monta o ambiente, nos comandos indicados.

Monte na ordem abaixo: cada etapa depende da anterior (sem rede não há DNS; sem DNS os nomes não resolvem; sem a CA não há HTTPS confiável).

---

## 3. Montagem

### 3.1 Rede, roteamento e NAT (SRV-INFRA)

1. IPs fixos gravados em `/etc/network/interfaces`, para sobreviver ao reboot: `enp0s8` com `172.16.0.1` e máscara `255.255.0.0`; `enp0s3` por DHCP (rede NAT do VirtualBox). Arquivo em `infra/etc/network/interfaces`. No SRV-MAIL o arquivo é o mesmo, com `172.16.0.2`, gateway `172.16.0.1` e DNS `172.16.0.1` (`mail/etc/network/interfaces`).
2. Encaminhamento de pacotes:
   ```
   echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
   sysctl -p
   ```
3. NAT e persistência das regras:
   ```
   apt install -y iptables-persistent
   iptables -t nat -A POSTROUTING -s 172.16.0.0/16 -o enp0s3 -j MASQUERADE
   netfilter-persistent save
   systemctl enable netfilter-persistent
   ```

**Verificação:** `sysctl net.ipv4.ip_forward` retorna `1`. `iptables -t nat -S POSTROUTING` mostra a regra MASQUERADE. Do cliente, `ping -c2 8.8.8.8` responde. Um `tcpdump -ni any icmp and host 8.8.8.8` no servidor mostra o `172.16.0.150` entrando por `enp0s8` e o `10.0.2.15` saindo por `enp0s3`.

### 3.2 DHCP (SRV-INFRA)

```
apt install -y isc-dhcp-server
```
- Em `/etc/default/isc-dhcp-server`, defina `INTERFACESv4="enp0s8"`, para o servidor atender só a rede interna.
- Copie `infra/etc/dhcp/dhcpd.conf` para `/etc/dhcp/` e **troque o MAC** da reserva pelo MAC real do cliente. O bloco da sub-rede é:
  ```
  subnet 172.16.0.0 netmask 255.255.0.0 {
    range 172.16.0.100 172.16.0.149;
    option domain-name-servers 172.16.0.1;
    option domain-name "g07rc2.com.br";
    option routers 172.16.0.1;
    option broadcast-address 172.16.255.255;
    host cliente_linux {
      hardware ethernet <MAC-DO-CLIENTE>;
      fixed-address 172.16.0.150;
    }
  }
  ```
- `dhcpd -t -cf /etc/dhcp/dhcpd.conf` e depois `systemctl enable --now isc-dhcp-server`.

**Verificação (CLI-01, como root):** `dhclient -r; dhclient -v`. Esperado: `DHCPACK of 172.16.0.150 from 172.16.0.1`. O `/etc/resolv.conf` traz `search g07rc2.com.br` e só `nameserver 172.16.0.1`.

### 3.3 DNS (SRV-INFRA)

```
apt install -y bind9 dnsutils
```
- Zona direta `g07rc2.com.br` (arquivo `/etc/bind/db.g07rc2.com.br`) e zona reversa `16.172.in-addr.arpa` (arquivo `/etc/bind/db.172.16`). Declarações em `named.conf.local`. Arquivos em `infra/etc/bind/`.
- Registros publicados:

| Nome | Tipo | Valor |
|---|---|---|
| `www.g07rc2.com.br` | A | `172.16.0.1` |
| `intranet.g07rc2.com.br` | A | `172.16.0.1` |
| `mail.g07rc2.com.br` | A | `172.16.0.2` |
| `g07rc2.com.br` | MX | `10 mail.g07rc2.com.br.` |
| `2.0.16.172.in-addr.arpa` | PTR | `srv-mail.g07rc2.com.br.` |

- Sempre aumente o **serial** da zona ao editá-la. Valide com `named-checkzone g07rc2.com.br /etc/bind/db.g07rc2.com.br`, depois `systemctl reload bind9`.

**Verificação (CLI-01):**
```
dig www.g07rc2.com.br +short          # 172.16.0.1
dig MX g07rc2.com.br +short           # 10 mail.g07rc2.com.br.
dig -x 172.16.0.2 +short              # srv-mail.g07rc2.com.br.
dig naoexiste.g07rc2.com.br           # status: NXDOMAIN, flag aa, SOA em AUTHORITY
```
O `SERVER:` da resposta deve ser `172.16.0.1`, o DNS recebido por DHCP.

### 3.4 SSH por chave (todas as máquinas)

- SRV-INFRA: em `/etc/ssh/sshd_config`, `Port 2288`, `PasswordAuthentication no` e `PermitRootLogin no`. Se a porta não mudar, verifique também o `ssh.socket`. Aplique com `sshd -t && systemctl restart ssh` e confira com `sshd -T | grep -Ei "^port|passwordauthentication|permitrootlogin"`.
- SRV-MAIL: porta 22, conta `aluno` criada com `useradd -m -s /bin/bash aluno` e `passwd aluno`.
- No cliente, como `aluno`:
  ```
  ssh-keygen -t ed25519
  ssh-copy-id -p 2288 aluno@172.16.0.1
  ssh-copy-id aluno@172.16.0.2
  ```
  Para o `ssh-copy-id`, a autenticação por senha precisa estar **temporariamente** habilitada no servidor de destino. Depois de instalar a chave, volte para `PasswordAuthentication no` e reinicie o `ssh`.

**Verificação (CLI-01):** `ssh -p 2288 aluno@172.16.0.1` e `ssh aluno@172.16.0.2` entram sem senha. Com `-o PubkeyAuthentication=no`, ambos respondem `Permission denied (publickey)`.

### 3.5 Autoridade certificadora local (SRV-INFRA)

Diretório de trabalho: `/etc/ssl/ca-g07`. **As chaves privadas nunca vão para o repositório.**

```
openssl genrsa -out ca-g07.key 4096                    # chave da CA (NÃO versionar)
openssl req -x509 -new -key ca-g07.key -sha256 -days 3650 -out ca-g07.crt -subj "/CN=ca-g07"
openssl genrsa -out g07-web.key 2048                   # chave do site (NÃO versionar)
openssl req -new -key g07-web.key -out g07-web.csr -subj "/CN=www.g07rc2.com.br"
printf "subjectAltName=DNS:www.g07rc2.com.br,DNS:intranet.g07rc2.com.br\n" > san.ext
openssl x509 -req -in g07-web.csr -CA ca-g07.crt -CAkey ca-g07.key -CAcreateserial \
  -out g07-web.crt -days 365 -sha256 -extfile san.ext
```
Modelo dos comandos: tamanhos de chave, prazos e `-subj` podem variar.

O certificado do e-mail (`mail.g07rc2.com.br`) fica em `/etc/ssl/mail/mail.crt` no SRV-MAIL (chave em `/etc/ssl/mail/mail.key`, não versionada) e foi assinado pela mesma CA.

O certificado da CA (`ca-g07.crt`, público) é importado no Firefox e no Thunderbird do cliente. É por isso que os certificados emitidos por ela passam na validação, que confere a cadeia de confiança e o nome do site.

### 3.6 Apache: dois sites, HTTPS e logs separados (SRV-INFRA)

```
apt install -y apache2 apache2-utils
a2enmod ssl rewrite auth_basic
```
- Dois VirtualHosts no mesmo IP, escolhidos por nome (`ServerName`): `www.g07rc2.com.br` e `intranet.g07rc2.com.br`. Arquivos em `infra/etc/apache2/sites-available/`. Cada site tem `DocumentRoot` e conteúdo próprios: `/var/www/www.g07rc2.com.br` e `/var/www/intranet.g07rc2.com.br`.
- Porta 80 redireciona para HTTPS com `301`. Porta 443 usa `/etc/ssl/ca-g07/g07-web.crt` e `/etc/ssl/ca-g07/g07-web.key` (a chave não é versionada).
- A intranet exige usuário e senha (autenticação básica):
  ```
  htpasswd -c /etc/apache2/.htpasswd admin        # define a senha; arquivo NÃO versionado
  ```
  A intranet usa `AuthType Basic` com `AuthUserFile /etc/apache2/.htpasswd` e `Require valid-user`.
- Logs separados por site em `/var/log/apache2/`: `www_acess.log`, `www_error.log`, `intranet_acess.log`, `intranet_error.log` (os nomes usam "acess", como configurado).
- `a2ensite` nos dois sites, `apache2ctl configtest` e `systemctl enable --now apache2`.

**Verificação (CLI-01, Firefox):** `http://www.g07rc2.com.br` redireciona para `https://` com cadeado fechado. O certificado lista `www` e `intranet` e foi emitido por `ca-g07`. A intranet pede usuário e senha. No servidor, `grep " 404 " /var/log/apache2/www_acess.log` e `grep " 401 " /var/log/apache2/intranet_acess.log` mostram as falhas provocadas.

### 3.7 Samba (SRV-INFRA)

```
apt install -y samba
smbpasswd -a aluno          # senha do Samba, separada da senha do Linux
```
- Duas pastas compartilhadas: `publico` (acesso anônimo) e `restrito` (apenas o usuário `aluno`, em `/srv/samba/restrito`). Definição em `infra/etc/samba/smb.conf`. Valide com `testparm` e `systemctl enable --now smbd`.

**Verificação (CLI-01, gerenciador de arquivos):** `smb://172.16.0.1`. A pasta `publico` abre como anônimo. A pasta `restrito` só abre com o usuário `aluno`, e um arquivo criado nela aparece em `/srv/samba/restrito` no servidor, com dono `aluno`.

### 3.8 E-mail (SRV-MAIL)

```
apt install -y postfix dovecot-core dovecot-imapd
```
- Duas contas de e-mail, `usuario1` e `usuario2`, como usuários Linux com caixa em Maildir. Senhas definidas com `passwd`.
- Postfix (`mail/etc/postfix/`):
  - `mynetworks = 127.0.0.0/8 172.16.0.0/16`
  - `smtpd_relay_restrictions = permit_mynetworks permit_sasl_authenticated defer_unauth_destination`
  - No `master.cf`, o serviço `submission` (porta 587) com `smtpd_tls_security_level=encrypt`, `smtpd_sasl_auth_enable=yes` e `smtpd_client_restrictions=permit_sasl_authenticated,reject`.
- Dovecot 2.4 (Debian 13), personalizações em `mail/etc/dovecot/conf.d/`:
  - `99-g07-tls.conf`: `ssl = required`, `ssl_server_cert_file = /etc/ssl/mail/mail.crt`, `ssl_server_key_file = /etc/ssl/mail/mail.key` (a chave não é versionada), `auth_allow_cleartext = no` e o socket de autenticação `/var/spool/postfix/private/auth` (modo `0660`, dono `postfix`), usado pelo Postfix para o SASL. No Dovecot 2.4 os nomes das diretivas mudaram em relação ao 2.3: `ssl_cert`, `ssl_key` e `disable_plaintext_auth` deixaram de ser reconhecidos.
  - `99-maildir.conf`: ajuste da caixa de entrada para `~/Maildir`.
  - IMAP com TLS na porta 993, com certificado emitido pela CA local.
- No Postfix, o SASL usa esse socket (`smtpd_sasl_type = dovecot` e `smtpd_sasl_path = private/auth`).
- `systemctl enable --now postfix dovecot`.

**Cliente (Thunderbird):** IMAP `mail.g07rc2.com.br`, porta 993, SSL/TLS. SMTP `mail.g07rc2.com.br`, porta 587, STARTTLS, método **Normal password**, usuário `usuario1` (sem o domínio).

**Verificação:**
- Do cliente: `openssl s_client -connect mail.g07rc2.com.br:993 -CAfile ca-g07.crt </dev/null | grep "Verify return"` retorna `0 (ok)`.
- Enviar de `usuario1` para `usuario2` e ler pelo IMAP.
- No SRV-MAIL: `journalctl --no-pager -o cat --since "1 hour ago" | grep -E "sasl_username|status=sent|imap-login: Login:"`.
- **Relação com o MX:** `dig MX g07rc2.com.br` aponta para `mail.g07rc2.com.br` (`172.16.0.2`), o servidor que aceita e entrega a mensagem. Como o domínio é local ao SRV-MAIL, o Postfix entrega direto na caixa (`relay=local`).

### 3.9 Cliente (CLI-01)

- Interface em DHCP, sem IP manual (o endereço vem da reserva).
- Importar `ca-g07.crt` no Firefox e no Thunderbird.
- Chave SSH conforme a seção 3.4.

---

## 4. Persistência (reinício das máquinas)

Reinicie nesta ordem: SRV-INFRA, SRV-MAIL, CLI-01 (o cliente depende do DHCP e do DNS do SRV-INFRA). Em cada uma, `bash scripts/verifica.sh` (versão da máquina):

- SRV-INFRA: `bind9`, `isc-dhcp-server`, `apache2`, `ssh`, `smbd` e `netfilter-persistent` ativos, regra MASQUERADE presente e `ip_forward = 1`.
- SRV-MAIL: `postfix`, `dovecot` e `ssh` ativos e `172.16.0.2/16` na interface.
- CLI-01: `172.16.0.150/16` sem digitar `dhclient`, `search g07rc2.com.br`, DNS `172.16.0.1`, `ping 8.8.8.8` e `dig www.g07rc2.com.br` respondendo.

---

## 5. Validação integrada (ordem da demonstração)

Cliente sem configuração manual de IP:

1. `dhclient -v` e `cat /etc/resolv.conf`: IP, gateway e DNS por DHCP.
2. `dig` de `www`, `intranet` e do MX do domínio.
3. `ssh -p 2288 aluno@172.16.0.1` e as permissões do compartilhamento (`smb://172.16.0.1`).
4. Os dois sites no Firefox, com login na intranet e HTTPS válido.
5. Envio e leitura de e-mail no Thunderbird.

---

## 6. Capturas de pacotes

| Arquivo | Conteúdo | Comentário |
|---|---|---|
| `capturas/captura_dhcp.pcap` | DORA (Discover, Offer, Request, ACK) | `docs/capturas-comentadas.md` |
| `capturas/captura_email.pcap` | SMTP na porta 587 com STARTTLS e handshake TLS 1.3 | `docs/capturas-comentadas.md` |
| `capturas/captura_dns.pcap` | Consultas A, MX, PTR e NXDOMAIN (complementar) | `docs/capturas-comentadas.md` |

Como gerar: `tcpdump -i enp0s8 -nn port 67 or port 68 -w captura_dhcp.pcap` no SRV-INFRA, ou `tshark -i enp0s3 -f "<filtro>" -w <arquivo>.pcap` no cliente, enquanto o tráfego é gerado.

---

---

## 7. Estrutura do repositório

```
README.md
docs/        topologia.png, plano de endereçamento, relatório, capturas comentadas
infra/etc/   network, dhcp, bind, apache2/sites-available, samba, ssh (sshd_config), iptables (rules.v4)
mail/etc/    postfix (main.cf, master.cf), dovecot
cliente/     configurações do cliente
scripts/     verifica.sh de cada máquina, comandos da CA
capturas/    arquivos .pcap
.gitignore
```

**Nunca versionar** (bloqueado pelo `.gitignore`): `*.key`, `.htpasswd`, `id_*`, `*.pem`, `*.csr`, arquivos do Samba com senhas e quaisquer senhas. Antes de cada commit:
```
grep -rIlE "PRIVATE KEY" . ; find . -name "*.key" -o -name ".htpasswd" -o -name "id_*"
```
Onde um arquivo de configuração tiver senha, use o marcador `<DEFINIR>`.