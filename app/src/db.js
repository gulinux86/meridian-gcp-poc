'use strict';

const { Pool } = require('pg');
const { log, errorFields } = require('./log');

function createDb({ host, database, user, timeoutMs }) {
  // Set from the Secret Manager read done on every request; new connections use the latest value.
  let currentPassword = null;

  const pool = new Pool({
    host,
    database,
    user,
    password: async () => currentPassword,
    port: 5432,
    // Cloud SQL enforces ENCRYPTED_ONLY. Server cert is not verified (traffic stays in the VPC);
    // production: Cloud SQL connector or verification against the instance CA.
    ssl: { rejectUnauthorized: false },
    max: 2,
    connectionTimeoutMillis: timeoutMs,
    query_timeout: timeoutMs,
    idleTimeoutMillis: 60_000,
  });

  // An idle client dropped by the server must not crash the process.
  pool.on('error', (err) => log('WARNING', 'idle db client error', errorFields(err)));

  return {
    setPassword(value) {
      currentPassword = value;
    },
    hasPassword() {
      return currentPassword !== null;
    },
    // Resolves only when Cloud SQL has answered SELECT 1 for this call.
    async ping() {
      const result = await pool.query('SELECT 1 AS ok');
      if (!result.rows.length || result.rows[0].ok !== 1) throw new Error('unexpected SELECT 1 result');
    },
    end() {
      return pool.end();
    },
  };
}

module.exports = { createDb };
