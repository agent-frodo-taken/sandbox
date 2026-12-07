# The docker profile's checks, appended to the others by ./box check.
section Docker
image=curlimages/curl:8.17.0
in_container() { docker run --rm --entrypoint sh "$image" -c "$1"; }
for _ in $(seq 30); do docker info >/dev/null 2>&1 && break; sleep 1; done
serve='while :; do printf "HTTP/1.0 200 OK\r\n\r\nok" | nc -l -p 8080 >/dev/null; done'
expect "the private daemon answers"            docker info
same "only its socket is mounted from it"      /run/dind "$(awk '$2 ~ /^\/run\/dind/ {print $2}' /proc/self/mounts)"
expect "pulls go through the proxy"            docker pull -q "$image"
expect "bind mounts of the workspace work"     docker run --rm -v "$work:/w" --entrypoint test "$image" -e "/w/$MARKER"
expect "containers reach allowed hosts via the proxy" in_container 'curl -sS -m 15 -o /dev/null https://registry-1.docker.io/v2/'
expect "builds reach allowed hosts via the proxy" sh -c "printf 'FROM $image\nRUN curl -sS -m 15 -o /dev/null https://registry-1.docker.io/v2/\n' | docker build -q --no-cache -"
refuse "containers: refused via proxy: example.org" in_container 'curl -sS -m 15 -o /dev/null https://example.org'
refuse "containers: no direct route"           in_container 'curl -sS -m 8 --noproxy "*" -o /dev/null https://1.1.1.1'
id=$(docker run -d --rm -p 18080:8080 --entrypoint sh "$image" -c "$serve" 2>/dev/null)
sleep 1
same "published ports are at docker:<port>"    ok "$(curl -s -m 5 http://docker:18080/)"
[ -n "$id" ] && docker rm -f "$id" >/dev/null 2>&1
refuse "containers can't see the host's files"  docker run --rm -v /:/h --entrypoint test "$image" -e /h/home/frodo
refuse "containers get no host devices"        docker run --rm --device /dev/snd --entrypoint true "$image"
same "the daemon has no host devices"          "" "$(docker run --rm -v /dev:/d --entrypoint sh "$image" -c 'ls /d/snd /d/dri /d/kvm 2>/dev/null')"
same "containers' limits apply"                67108864 "$(docker run --rm -m 64m --entrypoint cat "$image" /sys/fs/cgroup/memory.max)"
for other in $OTHER_PROXIES; do
    refuse "containers cannot reach instance ${other%%=*}" in_container "nc -z -w 3 ${other#*=} 8888"
done
