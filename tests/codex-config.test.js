'use strict';
/* Config-generation tests. Run: node --test tests/
   They execute codex_install.sh and fvcodex-patch.js against throwaway
   CODEX_HOME / HOME / APPDATA directories and assert on the generated
   config.toml. codex_install.ps1 writes real Windows User environment
   variables, so it is only checked statically (see the last describe block). */

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

const ROOT = path.resolve(__dirname, '..');
const ENDPOINT = 'https://codex.finnvnoi.top/backend-api/codex';

function tmpDir(label) {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'newllm-' + label + '-'));
}

/* Minimal TOML reader: enough for the flat key = value files we generate. */
function parseToml(text) {
  const doc = { top: {}, tables: {}, headers: [] };
  let cur = doc.top;
  text.split(/\r?\n/).forEach(function (raw) {
    const line = raw.replace(/\s+#.*$/, '').trim();
    if (!line) return;
    const h = line.match(/^\[([^\[\]]+)\]$/);
    if (h) {
      const name = h[1].trim();
      doc.headers.push(name);
      cur = doc.tables[name] = doc.tables[name] || {};
      return;
    }
    const kv = line.match(/^([A-Za-z0-9_.-]+)\s*=\s*(.*)$/);
    if (!kv) return;
    let v = kv[2].trim();
    if (v === 'true') v = true;
    else if (v === 'false') v = false;
    else if (/^".*"$/.test(v)) v = v.slice(1, -1);
    cur[kv[1]] = v;
  });
  return doc;
}

function runShell(mode, existingConfig, opts) {
  const home = tmpDir('sh-home');
  const codexHome = path.join(home, '.codex');
  fs.mkdirSync(codexHome, { recursive: true });
  if (existingConfig != null) fs.writeFileSync(path.join(codexHome, 'config.toml'), existingConfig);
  const env = Object.assign({}, process.env, {
    HOME: home, CODEX_HOME: codexHome, SHELL: '/bin/bash', CODEX_API_KEY: 'sk-test-key'
  });
  const exec = function (m, o) {
    const x = Object.assign({}, opts, o);
    const argv = [path.join(ROOT, 'codex_install.sh'), '--mode', m || mode, '--non-interactive'];
    if (x.fetch) argv.push('--fetch-models');
    if (x.ctx != null) argv.push('--context-window', String(x.ctx));
    return spawnSync('bash', argv, { env: env, encoding: 'utf8', cwd: ROOT });
  };
  const run = function (m, o) {
    const r = exec(m, o);
    assert.equal(r.status, 0, 'codex_install.sh failed: ' + r.stdout + r.stderr);
  };
  if (!(opts && opts.skipInitial)) run();
  return {
    home: codexHome,
    exec: exec,
    read: function () { return fs.readFileSync(path.join(codexHome, 'config.toml'), 'utf8'); },
    rerun: run,
    switchTo: function (m, o) { run(m, m === 'custom-endpoint' ? Object.assign({ fetch: false, ctx: undefined }, o) : o); },
    doctor: function () {
      return spawnSync('bash', [path.join(ROOT, 'codex_install.sh'), '--mode', mode, '--doctor'],
        { env: env, encoding: 'utf8', cwd: ROOT });
    }
  };
}

function runPatch(configMode, existingConfig, opts) {
  const base = tmpDir('js');
  const codexHome = path.join(base, 'codex-home');
  fs.mkdirSync(codexHome, { recursive: true });
  if (existingConfig != null) fs.writeFileSync(path.join(codexHome, 'config.toml'), existingConfig);
  const env = Object.assign({}, process.env, {
    CODEX_HOME: codexHome, APPDATA: path.join(base, 'Roaming'), LOCALAPPDATA: path.join(base, 'Local'),
    FVCODEX_SKIP_ENV: '1', CODEX_API_KEY: 'sk-test-key'
  });
  delete env.CODEX_BASE_URL;
  delete env.OAIC_USAGE_BASE_URL;
  delete env.CODEX_FETCH_MODELS;
  delete env.CODEX_CONTEXT_WINDOW;
  const exec = function (m, o) {
    const x = Object.assign({}, opts, o);
    const argv = [path.join(ROOT, 'fvcodex-patch.js'), '--config', '--config-mode=' + (m || configMode),
      '--no-vscode', '--base-url=https://codex.finnvnoi.top'];
    if (x.fetch) argv.push('--fetch-models');
    if (x.ctx != null) argv.push('--context-window=' + x.ctx);
    return spawnSync(process.execPath, argv, { env: env, encoding: 'utf8', cwd: ROOT });
  };
  const run = function (m, o) {
    const r = exec(m, o);
    assert.equal(r.status, 0, 'fvcodex-patch.js failed: ' + r.stdout + r.stderr);
  };
  if (!(opts && opts.skipInitial)) run();
  return {
    home: codexHome,
    exec: exec,
    read: function () { return fs.readFileSync(path.join(codexHome, 'config.toml'), 'utf8'); },
    rerun: run,
    switchTo: function (m, o) { run(m, m === 'custom-endpoint' ? Object.assign({ fetch: false, ctx: undefined }, o) : o); }
  };
}

const FETCH = { fetch: true };

const RETRY_KEYS = { request_max_retries: '6', stream_max_retries: '10', stream_idle_timeout_ms: '600000' };

function assertRetryKeys(p) {
  Object.keys(RETRY_KEYS).forEach(function (k) {
    assert.equal(p[k], RETRY_KEYS[k], k + ' should be ' + RETRY_KEYS[k]);
  });
}

const IMPLEMENTATIONS = [
  { name: 'codex_install.sh', run: runShell },
  { name: 'fvcodex-patch.js', run: runPatch }
];

IMPLEMENTATIONS.forEach(function (impl) {
  test.describe(impl.name + ' account mode follows codex-lb client-setup', function () {
    test('writes the codex-lb provider keys', function () {
      const cfg = parseToml(impl.run('account', undefined, FETCH).read());
      const p = cfg.tables['model_providers.codex'];
      assert.ok(p, 'model_providers.codex table missing');
      assert.equal(cfg.top.model_provider, 'codex');
      assert.equal(p.name, 'openai');
      assert.equal(p.base_url, ENDPOINT);
      assert.equal(p.model_catalog_url, ENDPOINT + '/models');
      assert.equal(p.wire_api, 'responses');
      assert.equal(p.supports_websockets, false);
      assert.equal(p.supports_standalone_web_search, true);
      assert.equal(p.requires_openai_auth, true);
      assert.equal(p.env_key, 'CODEX_API_KEY');
      assert.equal(cfg.top.model_catalog_json, undefined, 'account mode must not set model_catalog_json');
    });

    test('writes the stream retry and idle-timeout keys', function () {
      assertRetryKeys(parseToml(impl.run('account', undefined, FETCH).read()).tables['model_providers.codex']);
    });

    test('overwrites stale retry values and does not duplicate them', function () {
      const existing = '[model_providers.codex]\nstream_max_retries = 2\nrequest_max_retries = 1\n';
      const text = impl.run('account', existing, FETCH).read();
      assertRetryKeys(parseToml(text).tables['model_providers.codex']);
      assert.equal((text.match(/^\s*stream_max_retries\s*=/gm) || []).length, 1);
    });

    test('enables features.api_key_model_discovery', function () {
      const cfg = parseToml(impl.run('account', undefined, FETCH).read());
      assert.equal((cfg.tables.features || {}).api_key_model_discovery, true);
    });

    test('merges into an existing [features] table without duplicating it', function () {
      const existing = 'model = "x"\n\n[features]\nfoo = true\napi_key_model_discovery = false\n\n[model_providers.codex]\nname = "openai"\nbase_url = "http://old"\n';
      const cfg = parseToml(impl.run('account', existing, FETCH).read());
      assert.equal(cfg.headers.filter(function (h) { return h === 'features'; }).length, 1);
      assert.equal(cfg.tables.features.foo, true, 'unrelated [features] key was lost');
      assert.equal(cfg.tables.features.api_key_model_discovery, true);
    });

    test('does not create a duplicate features definition when features is an inline table', function () {
      const text = impl.run('account', 'features = { foo = true }\n', FETCH).read();
      assert.equal(parseToml(text).headers.filter(function (h) { return h === 'features'; }).length, 0);
      assert.match(text, /^features = \{ foo = true \}$/m);
    });

    test('replaces an existing provider table whose header has a trailing comment', function () {
      const text = impl.run('account', '[model_providers.codex] # mine\nname = "openai"\nbase_url = "http://old"\n', FETCH).read();
      const cfg = parseToml(text);
      assert.equal(cfg.headers.filter(function (h) { return h === 'model_providers.codex'; }).length, 1);
      assert.equal(cfg.tables['model_providers.codex'].base_url, ENDPOINT);
    });

    test('is idempotent: second run does not duplicate tables or keys', function () {
      const r = impl.run('account', undefined, FETCH);
      const first = r.read();
      r.rerun();
      const text = r.read();
      assert.equal(text, first, 'second run changed the config');
      const cfg = parseToml(text);
      assert.equal(cfg.headers.filter(function (h) { return h === 'features'; }).length, 1);
      assert.equal(cfg.headers.filter(function (h) { return h === 'model_providers.codex'; }).length, 1);
      assert.equal((text.match(/^\s*model_catalog_url\s*=/gm) || []).length, 1);
    });
  });


  test.describe(impl.name + ' account mode without fetching models (default)', function () {
    test('leaves model discovery to the native Codex catalog', function () {
      const cfg = parseToml(impl.run('account').read());
      const p = cfg.tables['model_providers.codex'];
      assert.equal(p.model_catalog_url, undefined, 'no model_catalog_url without fetch');
      assert.equal((cfg.tables.features || {}).api_key_model_discovery, false);
      assert.equal(cfg.top.model_context_window, undefined);
      assert.equal(cfg.top.model_catalog_json, undefined);
      assert.equal(p.base_url, ENDPOINT);
      assert.equal(p.requires_openai_auth, true);
      assert.equal(p.supports_websockets, false);
      assertRetryKeys(p);
    });

    test('a later run without fetch removes what a fetch install added', function () {
      const r = impl.run('account', undefined, FETCH);
      r.switchTo('account', { fetch: false, ctx: undefined });
      const cfg = parseToml(r.read());
      assert.equal(cfg.tables['model_providers.codex'].model_catalog_url, undefined);
      assert.equal(cfg.tables.features.api_key_model_discovery, false);
    });

    test('is idempotent', function () {
      const r = impl.run('account');
      const first = r.read();
      r.rerun();
      assert.equal(r.read(), first);
    });
  });

  test.describe(impl.name + ' account mode with fetch models and a context window', function () {
    test('blank context window writes no model_context_window', function () {
      const cfg = parseToml(impl.run('account', undefined, FETCH).read());
      assert.equal(cfg.top.model_context_window, undefined);
      assert.equal(cfg.tables['model_providers.codex'].model_catalog_url, ENDPOINT + '/models');
      assert.equal(cfg.tables.features.api_key_model_discovery, true);
    });

    test('a number is written as a top-level model_context_window', function () {
      const text = impl.run('account', undefined, { fetch: true, ctx: 200000 }).read();
      const cfg = parseToml(text);
      assert.equal(cfg.top.model_context_window, '200000');
      assert.equal(cfg.tables['model_providers.codex'].model_context_window, undefined, 'must be top level');
    });

    test('rerunning with another number overwrites it without duplicating', function () {
      const r = impl.run('account', undefined, { fetch: true, ctx: 200000 });
      r.switchTo('account', { ctx: 128000 });
      const text = r.read();
      assert.equal(parseToml(text).top.model_context_window, '128000');
      assert.equal((text.match(/^\s*model_context_window\s*=/gm) || []).length, 1);
    });

    test('a blank context window keeps a value the user set by hand', function () {
      const text = impl.run('account', 'model_context_window = 500000\n', FETCH).read();
      assert.equal(parseToml(text).top.model_context_window, '500000');
    });
  });

  test.describe(impl.name + ' custom-endpoint mode is unchanged', function () {
    test('installs the bundled catalog including the newer gpt models', function () {
      const r = impl.run('custom-endpoint');
      const installed = JSON.parse(fs.readFileSync(path.join(r.home, 'legacy_direct_model_catalog.json'), 'utf8'));
      const slugs = installed.models.map(function (m) { return m.slug; });
      ['gpt-6.3-astra', 'gpt-6.2-astra', 'gpt-6.2-sol'].forEach(function (slug) {
        assert.ok(slugs.indexOf(slug) >= 0, slug + ' missing from the installed catalog');
      });
    });

    test('also gets the stream retry and idle-timeout keys', function () {
      assertRetryKeys(parseToml(impl.run('custom-endpoint').read()).tables['model_providers.codex']);
    });

    test('keeps the retry keys when switching account -> custom-endpoint', function () {
      const r = impl.run('account', undefined, FETCH);
      r.switchTo('custom-endpoint');
      assertRetryKeys(parseToml(r.read()).tables['model_providers.codex']);
    });

    test('switching account -> custom-endpoint leaves no codex-lb discovery keys behind', function () {
      const r = impl.run('account', undefined, FETCH);
      r.switchTo('custom-endpoint');
      const cfg = parseToml(r.read());
      const p = cfg.tables['model_providers.codex'];
      assert.equal((cfg.tables.features || {}).api_key_model_discovery, undefined);
      assert.equal(p.model_catalog_url, undefined);
      assert.equal(p.supports_websockets, undefined);
      assert.equal(p.requires_openai_auth, undefined);
      assert.ok(cfg.top.model_catalog_json, 'custom mode must set model_catalog_json');
    });

    test('keeps unrelated [features] keys when switching to custom-endpoint', function () {
      const r = impl.run('account', '[features]\nfoo = true\n', FETCH);
      r.switchTo('custom-endpoint');
      assert.equal(parseToml(r.read()).tables.features.foo, true);
    });

    test('keeps the local catalog and does not add codex-lb discovery keys', function () {
      const cfg = parseToml(impl.run('custom-endpoint').read());
      const p = cfg.tables['model_providers.codex'];
      assert.ok(cfg.top.model_catalog_json, 'model_catalog_json missing');
      assert.equal(p.base_url, ENDPOINT);
      assert.equal(p.model_catalog_url, undefined);
      assert.equal(p.requires_openai_auth, undefined);
      assert.equal((cfg.tables.features || {}).api_key_model_discovery, undefined);
    });
  });
});

test.describe('codex_install.sh custom-endpoint keeps a user-owned model_catalog_url', function () {
  test('does not drop a catalog URL that is not the one the installer generates', function () {
    const text = runShell('custom-endpoint', '[model_providers.codex]\nmodel_catalog_url = "https://other.example/catalog.json"\n').read();
    assert.equal(parseToml(text).tables['model_providers.codex'].model_catalog_url, 'https://other.example/catalog.json');
  });
});

test.describe('codex_install.sh --doctor agrees with the generated config', function () {
  test('account mode install passes its own doctor check', function () {
    const r = runShell('account').doctor();
    assert.equal(r.status, 0, 'doctor rejected a fresh account install:\n' + r.stdout + r.stderr);
    assert.match(r.stdout, /configured for native-catalog mode/);
  });
});


test.describe('codex_install.sh validates the fetch options', function () {
  test('rejects a non-numeric context window', function () {
    const r = runShell('account', null, { fetch: true, ctx: 'abc', skipInitial: true }).exec();
    assert.notEqual(r.status, 0);
    assert.match(r.stderr, /context/i);
  });
  test('rejects a zero or negative context window', function () {
    assert.notEqual(runShell('account', null, { fetch: true, ctx: 0, skipInitial: true }).exec().status, 0);
    assert.notEqual(runShell('account', null, { fetch: true, ctx: -5, skipInitial: true }).exec().status, 0);
  });
  test('rejects --context-window without --fetch-models', function () {
    const r = runShell('account', null, { ctx: 200000, skipInitial: true }).exec();
    assert.notEqual(r.status, 0);
    assert.match(r.stderr, /fetch-models/);
  });
  test('rejects --fetch-models in custom-endpoint mode', function () {
    const r = runShell('custom-endpoint', null, { fetch: true, skipInitial: true }).exec();
    assert.notEqual(r.status, 0);
  });
});

test.describe('bundled legacy_direct_model_catalog.json', function () {
  const catalog = JSON.parse(fs.readFileSync(path.join(ROOT, 'legacy_direct_model_catalog.json'), 'utf8')).models;
  const gpt = catalog.filter(function (m) { return /^gpt-/.test(m.slug); });

  test('has the newer gpt models', function () {
    const slugs = catalog.map(function (m) { return m.slug; });
    ['gpt-6.3-astra', 'gpt-6.2-astra', 'gpt-6.2-sol'].forEach(function (slug) {
      assert.ok(slugs.indexOf(slug) >= 0, slug + ' missing');
    });
    assert.equal(new Set(slugs).size, slugs.length, 'duplicate slugs');
  });

  test('every gpt model offers Fast mode', function () {
    gpt.forEach(function (m) {
      assert.ok((m.service_tiers || []).some(function (t) { return t.id === 'priority' && t.name === 'Fast'; }), m.slug + ' has no Fast tier');
      assert.ok((m.additional_speed_tiers || []).indexOf('fast') >= 0, m.slug + ' has no fast speed tier');
    });
  });

  test('every gpt model offers low, medium, high, xhigh, max and ultra thinking', function () {
    gpt.forEach(function (m) {
      const levels = (m.supported_reasoning_levels || []).map(function (l) { return l.effort; });
      ['low', 'medium', 'high', 'xhigh', 'max', 'ultra'].forEach(function (lv) {
        assert.ok(levels.indexOf(lv) >= 0, m.slug + ' lacks ' + lv);
      });
    });
  });

  test('the newer gpt models are listed and have unique priorities', function () {
    ['gpt-6.3-astra', 'gpt-6.2-astra', 'gpt-6.2-sol'].forEach(function (slug) {
      assert.equal(catalog.find(function (m) { return m.slug === slug; }).visibility, 'list');
    });
    const pr = catalog.map(function (m) { return m.priority; });
    assert.equal(new Set(pr).size, pr.length, 'duplicate priorities');
  });
});

test.describe('codex_install.ps1 (static check; running it would write real User env vars)', function () {
  const ps1 = fs.readFileSync(path.join(ROOT, 'codex_install.ps1'), 'utf8');

  test('account mode keeps websockets off', function () {
    assert.match(ps1, /\$ProviderWebsocketsValue\s*=\s*if\s*\(\$Mode -eq 'account'\)\s*\{\s*'false'\s*\}/);
  });
  test('doctor check expects websockets = false', function () {
    assert.match(ps1, /supports_websockets\\s\*=\\s\*false/);
    assert.doesNotMatch(ps1, /supports_websockets\\s\*=\\s\*true/);
  });
  test('writes the stream retry keys for both modes', function () {
    ['request_max_retries', 'stream_max_retries', 'stream_idle_timeout_ms'].forEach(function (k) {
      assert.match(ps1, new RegExp("-TableName \\$providerTable -Key '" + k + "'"));
    });
  });
  test('has -FetchModels and -ContextWindow parameters', function () {
    assert.match(ps1, /\[switch\]\$FetchModels/);
    assert.match(ps1, /\[string\]\$ContextWindow/);
  });
  test('asks whether to fetch models, only for account mode', function () {
    assert.match(ps1, /Fetch the model list from the API\?/);
    assert.match(ps1, /Context window override/);
  });
  test('writes api_key_model_discovery as true or false and model_context_window', function () {
    assert.match(ps1, /-Key 'api_key_model_discovery' -EncodedValue \$discoveryValue/);
    assert.match(ps1, /-Key 'model_context_window'/);
  });
  test('passes the choice to fvcodex-patch.js through the environment', function () {
    assert.match(ps1, /\$env:CODEX_FETCH_MODELS/);
    assert.match(ps1, /\$env:CODEX_CONTEXT_WINDOW/);
  });
  test('writes model_catalog_url and features.api_key_model_discovery', function () {
    assert.match(ps1, /-Key 'model_catalog_url'/);
  });
});
