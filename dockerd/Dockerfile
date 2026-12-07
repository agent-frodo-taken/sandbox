# A private Docker daemon for an instance with the docker profile. It runs as
# the sidecar `docker` (profiles/docker/compose.yaml); see agentbox-dockerd.
FROM docker:29-dind
RUN apk add --no-cache socat
COPY agentbox-dockerd /usr/local/bin/
ENTRYPOINT ["/usr/local/bin/agentbox-dockerd"]
