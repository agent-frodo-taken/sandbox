# The only way out of the agent's network. Lets through requests to the hosts
# in policy/allowlist.txt and refuses everything else.
FROM alpine:3
RUN apk add --no-cache squid
COPY squid.conf /etc/squid/squid.conf
# Squid starts as root in the container (your own user on the host, under
# rootless Docker), reads the mounted allowlist, then drops to its own user.
ENTRYPOINT ["squid", "-N", "-f", "/etc/squid/squid.conf"]
