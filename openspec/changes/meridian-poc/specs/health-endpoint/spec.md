## ADDED Requirements

### Requirement: Exact response shape
The service SHALL expose a public `GET /health` returning HTTP 200, `Content-Type: application/json`, and a JSON object with exactly the string keys `candidate`, `commit`, `region`, `db`, `secret` in that order and no others.

#### Scenario: Healthy service
- **WHEN** an unauthenticated client calls `GET https://<service-url>/health` and both checks succeed
- **THEN** the body is `{"candidate":"<CANDIDATE_NAME>","commit":"<short sha>","region":"europe-west1","db":"ok","secret":"ok"}`

#### Scenario: No extra keys
- **WHEN** the body is parsed
- **THEN** it has exactly five keys

### Requirement: Configuration-derived identity fields
`candidate`, `commit` and `region` SHALL come from `CANDIDATE_NAME`, `COMMIT_SHA` and `REGION` set by Terraform. `commit` MUST equal the short git SHA used as the running image tag; `region` MUST equal the Terraform `region` variable.

#### Scenario: Commit identifies image
- **WHEN** the image tagged `a1b2c3d` is deployed
- **THEN** `/health` returns `"commit":"a1b2c3d"`

### Requirement: Per-request database check
`db` SHALL be `"ok"` only if a `SELECT 1` against Cloud SQL completed successfully during that request; otherwise `"error"`. The value MUST NOT be hardcoded, defaulted, or cached across requests.

#### Scenario: Query succeeds
- **WHEN** `SELECT 1` returns during the request
- **THEN** `"db":"ok"`

#### Scenario: Database unavailable
- **WHEN** connection, authentication, or the query fails, or the connection or query exceeds its 3 s timeout
- **THEN** `"db":"error"` and the response is still HTTP 200

#### Scenario: Cold start
- **WHEN** the first request reaches a newly started instance with healthy dependencies
- **THEN** the Secret Manager reads and `SELECT 1` complete within their 3 s timeouts and the response reports `"db":"ok"` and `"secret":"ok"`

### Requirement: Per-request secret check
`secret` SHALL be `"ok"` only if Secret Manager `accessSecretVersion` calls for both the API token and the DB password succeeded during that request, each within a 3 s timeout, under the app's own service account; otherwise `"error"`. The value MUST NOT be hardcoded or cached across requests, and secret values MUST NOT appear in responses or logs.

#### Scenario: Secret read succeeds
- **WHEN** the access call returns during the request
- **THEN** `"secret":"ok"`

#### Scenario: Access revoked
- **WHEN** the app SA's accessor binding on the token secret is removed
- **THEN** the next request returns `"secret":"error"`

### Requirement: No other routes
The service SHALL expose no route other than `GET /health`.

#### Scenario: Unknown route
- **WHEN** any other path or method is requested
- **THEN** HTTP 404 is returned
