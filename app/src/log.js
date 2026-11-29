'use strict';

// Single-line JSON on stdout so Cloud Logging parses severity. Never pass secret values here.
function log(severity, message, fields = {}) {
  process.stdout.write(JSON.stringify({ severity, message, ...fields }) + '\n');
}

// Only code and message: full error objects from client libraries can carry request metadata.
function errorFields(err) {
  return { errorCode: err && err.code, error: err && err.message };
}

module.exports = { log, errorFields };
