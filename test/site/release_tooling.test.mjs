import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");

function findPython() {
  for (const cmd of ["python3", "python"]) {
    const probe = spawnSync(cmd, ["--version"], { encoding: "utf8" });
    if (probe.status === 0) return cmd;
  }
  throw new Error("Python interpreter not found");
}

function runClientConfig(args, env = {}) {
  const python = findPython();
  return spawnSync(python, [path.join(root, "tool/client_config.py"), ...args], {
    env: { ...process.env, SUPABASE_URL: "", SUPABASE_PUBLISHABLE_KEY: "", ...env },
    encoding: "utf8",
  });
}

function runBashScript(relPath, args = [], options = {}) {
  const script = readFileSync(path.join(root, relPath), "utf8").replace(/\r\n/g, "\n");
  return spawnSync("bash", ["-s", "--", ...args], {
    input: script,
    encoding: "utf8",
    ...options,
  });
}

function runReleasePlan(pubspecContent, env = {}) {
  const dir = mkdtempSync(path.join(tmpdir(), "grindset-plan-"));
  try {
    writeFileSync(path.join(dir, "pubspec.yaml"), pubspecContent, "utf8");
    const result = runBashScript("tool/release_plan.sh", [], {
      cwd: dir,
      env: {
        ...process.env,
        GITHUB_EVENT_NAME: "pull_request",
        GITHUB_REF: "refs/pull/1/merge",
        GITHUB_OUTPUT: "output.txt",
        WSLENV: "GITHUB_EVENT_NAME:GITHUB_REF:GITHUB_OUTPUT",
        ...env,
      },
    });
    const output = result.status === 0 ? readFileSync(path.join(dir, "output.txt"), "utf8") : "";
    return { ...result, output };
  } finally {
    try {
      rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
    } catch {}
  }
}

test("client_config.py enforces --require, https:// URL, trimming, and publishable keys", () => {
  const dir = mkdtempSync(path.join(tmpdir(), "grindset-cfg-"));
  const out = path.join(dir, "config.json");
  try {
    assert.equal(runClientConfig([out]).status, 0);
    assert.deepEqual(JSON.parse(readFileSync(out, "utf8")), { SUPABASE_URL: "", SUPABASE_PUBLISHABLE_KEY: "" });

    assert.notEqual(runClientConfig(["--require", out]).status, 0);
    assert.notEqual(runClientConfig(["--require", out], { SUPABASE_URL: "   ", SUPABASE_PUBLISHABLE_KEY: "   " }).status, 0);
    assert.notEqual(
      runClientConfig(["--require", out], {
        SUPABASE_URL: "http://example.supabase.co",
        SUPABASE_PUBLISHABLE_KEY: "sb_publishable_abc123",
      }).status,
      0,
    );
    assert.notEqual(
      runClientConfig(["--require", out], {
        SUPABASE_URL: "https://example.supabase.co",
        SUPABASE_PUBLISHABLE_KEY: "sb_publishable_",
      }).status,
      0,
    );

    const adminPayload = Buffer.from(JSON.stringify({ role: "service_role" })).toString("base64url");
    assert.notEqual(
      runClientConfig(["--require", out], {
        SUPABASE_URL: "https://example.supabase.co",
        SUPABASE_PUBLISHABLE_KEY: `hdr.${adminPayload}.sig`,
      }).status,
      0,
    );

    const ok = runClientConfig(["--require", out], {
      SUPABASE_URL: "  https://example.supabase.co  ",
      SUPABASE_PUBLISHABLE_KEY: "  sb_publishable_abc123  ",
    });
    assert.equal(ok.status, 0, ok.stderr);
    assert.deepEqual(JSON.parse(readFileSync(out, "utf8")), {
      SUPABASE_URL: "https://example.supabase.co",
      SUPABASE_PUBLISHABLE_KEY: "sb_publishable_abc123",
    });

    const anonPayload = Buffer.from(JSON.stringify({ role: "anon" })).toString("base64url");
    assert.equal(
      runClientConfig(["--require", out], {
        SUPABASE_URL: "https://example.supabase.co",
        SUPABASE_PUBLISHABLE_KEY: `hdr.${anonPayload}.sig`,
      }).status,
      0,
    );
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("release_plan.sh accepts strict X.Y.Z(+N) versions and rejects pre-release or malformed versions", () => {
  const validWithBuild = runReleasePlan("name: grindset\nversion: 1.7.5+1\n");
  assert.equal(validWithBuild.status, 0, validWithBuild.stderr);
  assert.match(validWithBuild.output, /^version=1\.7\.5$/m);
  assert.match(validWithBuild.output, /^release=false$/m);

  const validPlain = runReleasePlan("name: grindset\nversion: 2.0.0\r\n");
  assert.equal(validPlain.status, 0, validPlain.stderr);
  assert.match(validPlain.output, /^version=2\.0\.0$/m);

  for (const bad of [
    "name: grindset\nversion: 1.7.5-beta.1+1\n",
    "name: grindset\nversion: 1.7.5-rc1\n",
    "name: grindset\nversion: 1.7\n",
    "name: grindset\nversion: 1.7.5.0\n",
    "name: grindset\nversion: 1.7.5+abc\n",
    "name: grindset\nversion: 1.7.5 extra\n",
  ]) {
    const res = runReleasePlan(bad);
    assert.notEqual(res.status, 0, `expected failure for ${bad}`);
  }
});

test("play_upload.sh validates empty service account JSON and hardens curl/jq usage", () => {
  const syntax = spawnSync("bash", ["-n"], {
    input: readFileSync(path.join(root, "tool/play_upload.sh"), "utf8").replace(/\r\n/g, "\n"),
    encoding: "utf8",
  });
  assert.equal(syntax.status, 0, syntax.stderr);

  const res = runBashScript("tool/play_upload.sh", ["app.aab", "alpha", "1.7.5"], {
    env: { ...process.env, PLAY_SERVICE_ACCOUNT_JSON: "", WSLENV: "PLAY_SERVICE_ACCOUNT_JSON" },
  });
  assert.notEqual(res.status, 0);
  assert.match(res.stderr, /PLAY_SERVICE_ACCOUNT_JSON/);

  const script = readFileSync(path.join(root, "tool/play_upload.sh"), "utf8");
  assert.match(script, /-H 'Content-Length: 0' "\$api\/\$edit:commit"/);
  assert.match(script, /--connect-timeout 30 --max-time 300/);
  assert.match(script, /chmod 600/);
  assert.match(script, /call -K "\$token_cfg"/);
  assert.match(script, /call -K "\$auth_cfg"/);
  assert.doesNotMatch(script, /jq -r /);
  assert.doesNotMatch(script, /--data-urlencode "assertion=/);
});

test("workflows and web-ext lockfile enforce release hardening invariants", () => {
  const verify = readFileSync(path.join(root, ".github/workflows/verify.yml"), "utf8");
  const androidRelease = readFileSync(path.join(root, ".github/workflows/android-release.yml"), "utf8");
  const webExtPkg = JSON.parse(readFileSync(path.join(root, "tool/web-ext/package.json"), "utf8"));
  const webExtLock = JSON.parse(readFileSync(path.join(root, "tool/web-ext/package-lock.json"), "utf8"));

  assert.equal(webExtPkg.dependencies["web-ext"], "10.8.0");
  assert.equal(webExtLock.packages["node_modules/web-ext"].version, "10.8.0");

  assert.match(
    verify,
    /if: \(github\.event_name == 'workflow_dispatch' && github\.ref == 'refs\/heads\/main'\) \|\| needs\.release-plan\.outputs\.release == 'true'/,
  );
  assert.doesNotMatch(verify, /secrets:\s*inherit/);
  assert.match(verify, /npm ci --ignore-scripts/);
  assert.match(verify, /\.\/tool\/web-ext\/node_modules\/\.bin\/web-ext sign/);
  assert.doesNotMatch(verify, /npx -y web-ext/);
  assert.doesNotMatch(verify, /https:\/\/x-access-token:\$RELEASES_TOKEN@/);
  assert.match(verify, /http\.https:\/\/github\.com\/\.extraheader/);
  assert.match(verify, /trap 'rm -rf "\$site_dir"' EXIT/);
  assert.match(verify, /-name '\*\.test\.js' -o -name 'package\.json'/);
  assert.match(verify, /cleanup-drafts:/);
  // Drafts go only after a release is published; a manual run keeps its builds.
  assert.match(
    verify,
    /cleanup-drafts:[\s\S]*?if: always\(\) && needs\.release-plan\.outputs\.release == 'true' && needs\.publish\.result == 'success'\r?\n/,
  );
  assert.doesNotMatch(
    verify.slice(verify.indexOf("cleanup-drafts:")).split("\n").find(line => line.includes("if:")),
    /workflow_dispatch/,
  );
  // The derived Basic credential is masked before it can reach any log.
  const maskAt = verify.indexOf('echo "::add-mask::$auth_value"');
  assert.ok(maskAt > 0 && maskAt < verify.indexOf('export GIT_CONFIG_VALUE_0="$auth_header"'));
  assert.match(verify, /gh release download "ci-\$GITHUB_RUN_ID-signed"/);
  assert.match(verify, /gh release download "ci-\$GITHUB_RUN_ID-windows"/);
  assert.match(verify, /gh release delete "ci-\$GITHUB_RUN_ID-\$part"/);
  assert.match(verify, /TAG: ci-\$\{\{ github\.run_id \}\}-android/);
  assert.match(verify, /TAG: ci-\$\{\{ github\.run_id \}\}-windows/);
  assert.doesNotMatch(verify, /run_attempt|RUN_ATTEMPT/);
  assert.doesNotMatch(androidRelease, /run_attempt|RUN_ATTEMPT/);

  const pubGetIdx = androidRelease.indexOf("flutter pub get");
  const decodeIdx = androidRelease.indexOf("base64 --decode");
  assert.ok(pubGetIdx > 0 && decodeIdx > pubGetIdx, "flutter pub get must run before decoding keystore");
  assert.match(androidRelease, /tool\/client_config\.py --require/);
  const jobEnvBlock = androidRelease.slice(androidRelease.indexOf("env:"), androidRelease.indexOf("steps:"));
  assert.doesNotMatch(jobEnvBlock, /KEYSTORE|KEY_PASSWORD|KEY_ALIAS/);
  assert.match(androidRelease, /TAG: ci-\$\{\{ github\.run_id \}\}-signed/);
});
