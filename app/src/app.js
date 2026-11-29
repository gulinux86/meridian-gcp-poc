'use strict';

const express = require('express');
const { log, errorFields } = require('./log');

/**
 * deps.readSecret(name) -> Promise<string>   Secret Manager read
 * deps.db                                    { setPassword, hasPassword, ping }
 * config: candidate, commit, region, apiTokenSecret, dbPasswordSecret
 */
function createApp(deps, config) {
  const app = express();
  app.disable('x-powered-by');

  app.get('/health', async (req, res, next) => {
    // Express also routes HEAD to GET handlers; only GET is part of the contract.
    if (req.method !== 'GET') return next();

    // Key order is fixed by insertion order. Both checks start as "error" and only become "ok"
    // after their call succeeds during this request.
    const body = {
      candidate: config.candidate,
      commit: config.commit,
      region: config.region,
      db: 'error',
      secret: 'error',
    };

    // Step 1 (C3): read both secrets through the Secret Manager API on every request.
    const [token, password] = await Promise.allSettled([
      deps.readSecret(config.apiTokenSecret),
      deps.readSecret(config.dbPasswordSecret),
    ]);
    if (token.status === 'rejected') log('ERROR', 'api token secret read failed', errorFields(token.reason));
    if (password.status === 'rejected') log('ERROR', 'db password secret read failed', errorFields(password.reason));
    if (token.status === 'fulfilled' && password.status === 'fulfilled') body.secret = 'ok';
    if (password.status === 'fulfilled') deps.db.setPassword(password.value);

    // Step 2 (C6): SELECT 1 against Cloud SQL on this request.
    if (deps.db.hasPassword()) {
      try {
        await deps.db.ping();
        body.db = 'ok';
      } catch (err) {
        log('ERROR', 'db check failed', errorFields(err));
      }
    } else {
      log('ERROR', 'db check skipped: no password has been read yet');
    }

    res.set('Cache-Control', 'no-store');
    res.status(200).json(body);
  });

  // The API exposes no other route (C7).
  app.use((req, res) => res.status(404).json({ error: 'not found' }));

  return app;
}

module.exports = { createApp };
