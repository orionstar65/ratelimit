# See https://console.chainguard.dev/org/pryoninc.com/images/public/image/envoy-ratelimit-fips/versions?authRefresh=done
FROM --platform=linux/amd64 us-docker.pkg.dev/operations-214718/chainguarddirect/pryoninc.com/envoy-ratelimit-fips:v0.0.0_git20260602 AS upstream

# See https://console.chainguard.dev/org/pryoninc.com/images/public/image/busybox-fips/versions
FROM --platform=linux/amd64 us-docker.pkg.dev/operations-214718/chainguarddirect/pryoninc.com/busybox-fips:v1.37

USER root

# Add pryong group and pryon user so the service does not run as root.
RUN addgroup -S pryong \
  && adduser -S pryon -G pryong -h /pryon \
  && mkdir -p /ratelimit/config \
  && chmod a+rwx /ratelimit /ratelimit/config

# Copy the ratelimit executable from the upstream image.
COPY --chown=pryon:pryong --from=upstream /bin/ratelimit /bin/ratelimit

USER pryon

# Start the ratelimit executable. Configuration is supplied at runtime by the
# Helm chart: the config is staged into /ratelimit/config (emptyDir) by the
# stage-config init container, and RUNTIME_ROOT=/ + RUNTIME_SUBDIRECTORY=ratelimit
# point ratelimit at /ratelimit/config/config.yaml. See
# helm/ratelimit/values_template.yaml.
ENTRYPOINT ["/bin/ratelimit"]
