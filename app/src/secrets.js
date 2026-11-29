'use strict';

const { SecretManagerServiceClient } = require('@google-cloud/secret-manager');
const { withTimeout } = require('./timeout');

// Runs under the Cloud Run service's own service account (Application Default Credentials).
function createSecretReader({ timeoutMs, createClient = () => new SecretManagerServiceClient() }) {
  let client = null;

  // secretName: projects/<p>/secrets/<id>. Returns the payload of the latest version.
  return async function readSecret(secretName) {
    if (!client) client = createClient();
    const current = client;
    try {
      const call = current.accessSecretVersion(
        { name: `${secretName}/versions/latest` },
        { timeout: timeoutMs, maxRetries: 0 },
      );
      const [version] = await withTimeout(call, timeoutMs, 'secret read');
      const data = version.payload && version.payload.data;
      if (!data || data.length === 0) throw new Error('secret payload is empty');
      return data.toString('utf8');
    } catch (err) {
      // The gax client caches a failed stub/credential initialisation; drop it so the next
      // request starts from a fresh client instead of failing forever.
      if (client === current) {
        client = null;
        Promise.resolve(current.close()).catch(() => {});
      }
      throw err;
    }
  };
}

module.exports = { createSecretReader };
