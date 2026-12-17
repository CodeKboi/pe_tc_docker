Put `librelane-get-lib-voltage-gzip.patch` here (it was not part of this
bundle). The Dockerfile COPYs it, so `docker build` fails at that step until
it is present. Pulling `ghcr.io/siva-21/pe-verif:2026.10` does not need it.
