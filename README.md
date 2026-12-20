# Pilot Service (zidos-dev/autopilot-pilot)

Isolated non-secret Linux HTTP pilot service for the Zidos development
autopilot (Wave 3 / WP-08). The service is a tiny static HTTP endpoint served
by busybox `httpd` inside an OCI image built by our own CI.

## Landed precedent

`www/diagnostics` is a JSON document served at `/diagnostics`:
`{"status":"ok","version":"v1"}`. Changes must keep the `status: ok` baseline
and declare their version-specific invariant.
autopilot-pilot is verified end-to-end by autopilotd v2 (base_branch-hardened Merger + staging-deployer).
