'use strict';

const { createApp } = require('./app');
const { createDb } = require('./db');
const { createSecretReader } = require('./secrets');
const { log } = require('./log');

// 3 s per call: covers a cold start (gRPC channel setup, TLS + auth to Cloud SQL).
const TIMEOUT_MS = 3000;

function env(name) {
  const value = process.env[name];
  if (!value) log('WARNING', `environment variable ${name} is not set`);
  return value || '';
}

const config = {
  candidate: env('CANDIDATE_NAME'),
  commit: env('COMMIT_SHA'),
  region: env('REGION'),
  apiTokenSecret: env('API_TOKEN_SECRET'),
  dbPasswordSecret: env('DB_PASSWORD_SECRET'),
};

const db = createDb({
  host: env('DB_HOST'),
  database: env('DB_NAME'),
  user: env('DB_USER'),
  timeoutMs: TIMEOUT_MS,
});

const app = createApp({ readSecret: createSecretReader({ timeoutMs: TIMEOUT_MS }), db }, config);

const port = Number(process.env.PORT) || 8080;
const server = app.listen(port, () => log('INFO', 'listening', { port, commit: config.commit }));

// Client libraries can leave internal promises rejected (e.g. a failed credential lookup rejects
// the stub promise of every RPC method, not only the one awaited). Log them instead of letting
// Node exit: a transient auth error must not take the instance down.
process.on('unhandledRejection', (reason) => {
  log('ERROR', 'unhandled promise rejection', { error: reason && reason.message });
});

// Cloud Run sends SIGTERM before stopping an instance.
process.on('SIGTERM', () => {
  log('INFO', 'SIGTERM received, shutting down');
  server.close(() => db.end().finally(() => process.exit(0)));
});
