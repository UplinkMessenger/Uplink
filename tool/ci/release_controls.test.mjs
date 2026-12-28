// Rules the CI workflows must keep: actions pinned to a commit, write access only in reviewed jobs, and no pull request
// code in the jobs that publish. Reads the YAML in .github/workflows and tool/ci with Ruby. Run with node --test.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../', import.meta.url));
const read = path => readFileSync(join(root,path),'utf8');
const folders = ['.github/workflows','tool/ci'];
// Also cover flattened release checkouts, where there are no longer gitlinks.
for (const parent of ['.', 'packages', 'native']) {
  if (!existsSync(join(root,parent))) continue;
  for (const entry of readdirSync(join(root,parent), { withFileTypes:true })) {
    if (!entry.isDirectory() || entry.name.startsWith('.')) continue;
    const dir = join(parent, entry.name, '.github/workflows');
    if (existsSync(join(root,dir))) folders.push(dir);
  }
}
const paths = folders.flatMap(dir => readdirSync(join(root,dir)).filter(name => /\.ya?ml$/.test(name)).map(name => join(dir,name)));
// Parse YAML, including inline maps and quoted references. Use the runner's Ruby standard library.
const workflows = JSON.parse(execFileSync('ruby', ['-ryaml','-rjson','-e',
  'puts JSON.generate(ARGV.to_h { |p| [p, YAML.safe_load(File.read(p))] })', ...paths], {cwd:root,encoding:'utf8'}));

const writes = {
  'tool/ci/messaging-tests.yml': {results:'contents'},
  'tool/ci/messaging-quality.yml': {report:'contents'},
  'tool/ci/messaging-builds.yml': {report:'contents'},
  'tool/ci/messaging-parts.yml': {results:'contents'},
  'tool/ci/messaging-badges.yml': {draw:'contents'},
  // Its README's picture, onto a branch of its own.
  'native/core/.github/workflows/test.yml': {picture:'contents'},
  'tool/ci/messaging-e2e.yml': {publish:'contents'},
  'tool/ci/messaging-security.yml': {say:'contents'},
  '.github/workflows/windows.yml': {installer:'id-token'},
  '.github/workflows/live-relays.yml': {publish:'contents'},
  '.github/workflows/project-status.yml': {publish:'contents'},
  '.github/workflows/relay.yml': {stage:'contents', image:'packages', names:'packages', release:'contents', latest:'packages'},
};
function check(path, workflow) {
  function permissions(map, job) {
    assert.ok(map && typeof map === 'object' && !Array.isArray(map), path + ' must declare permissions');
    for (const [scope,value] of Object.entries(map)) {
      if (value === 'none' || value === 'read') continue;
      assert.equal(value,'write', path);
      assert.equal(writes[path]?.[job], scope, path + ' unreviewed write in ' + job);
    }
  }
  permissions(workflow.permissions);
  for (const [key,job] of Object.entries(workflow.jobs)) {
    if ('permissions' in job) permissions(job.permissions,key);
    for (const {uses} of [job,...(job.steps ?? [])]) {
      if (uses == null || uses.startsWith('./')) continue;
      assert.match(uses, /^[^@\s]+@[a-f0-9]{40}$/, path + ' ' + uses);
    }
  }
}
test('external workflow actions are immutable and writes are limited to reviewed jobs', () => {
  for (const [path, workflow] of Object.entries(workflows)) check(path, workflow);
  for (const path of Object.keys(writes)) assert.ok(workflows[path],path);
  const sample = {permissions:{},jobs:{build:{steps:[{uses:'actions/checkout@v4'}]}}};
  assert.throws(()=>check('sample',sample),/checkout/);
  sample.jobs.build.steps = [];
  sample.jobs.build.permissions = {contents:'write'};
  assert.throws(()=>check('sample',sample),/unreviewed/);
});

test('relay checks and archives use the Uplink release version', () => {
  const {check, program} = workflows['.github/workflows/relay.yml'].jobs;
  const manifest = 'pubspec.yaml';
  assert.match(read(manifest), /^version: \d+\.\d+\.\d+/m);
  for (const step of [check.steps.find(s => s.id === 'version'), program.steps.find(s => s.name === 'Pack')]) {
    assert.equal(step['working-directory'] ?? '.', '.');
    assert.ok(step.run.split('\n').some(line => /version=.*sed /i.test(line) && line.includes(manifest)), step.name);
  }
});

test('relay CI uses both native programs in the production runtime and gates promotion', () => {
  const {jobs} = workflows['.github/workflows/relay.yml'];
  const {program,image,stage,names,release,latest} = jobs;
  assert.deepEqual(image.strategy.matrix.include.map(x=>x.platform).sort(),['linux/amd64','linux/arm64']);
  assert.deepEqual(image.strategy.matrix.include.map(x=>x.arch),program.strategy.matrix.include.map(x=>x.arch));
  const build = image.steps.find(s=>s.id === 'build');
  assert.equal(build.with.file,'services/relay/Dockerfile');
  assert.equal(build.with['build-args'],'PROGRAM_SOURCE=prebuilt');
  assert.match(build.with.outputs,/push-by-digest=true/);
  const smoke = image.steps.findIndex(s=>s.run?.includes('/readyz'));
  assert.ok(smoke > image.steps.indexOf(build) && smoke < image.steps.findIndex(s=>s.name==='Note the digest'));
  for (const expected of ['.Architecture','image.revision','65532:65532','ca-certificates.crt','curl','sha256sum','.ready == true']) {
    assert.ok(image.steps[smoke].run.includes(expected),expected);
  }
  assert.deepEqual(image.needs,['check','program']);
  assert.deepEqual(stage.needs,['check','program','image']);
  assert.deepEqual(names.needs,['check','image','stage']);
  assert.deepEqual(release.needs,['check','names']);
  assert.deepEqual(latest.needs,['check','names','release']);
  assert.match(stage.if,/!inputs.images_only/);
  assert.match(release.if,/!inputs.images_only/);
  assert.match(names.if,/needs.image.result == 'success'.*inputs.images_only && needs.stage.result == 'skipped'/);
  assert.match(latest.if,/needs.names.result == 'success'.*inputs.images_only && needs.release.result == 'skipped'/);
  assert.match(JSON.stringify(stage),/--draft /);
  assert.match(JSON.stringify(release),/--draft=false/);
  for (const [name,job] of Object.entries(jobs)) {
    for (const {run} of job.steps) {
      if (!run) continue;
      execFileSync('bash',['-n'],{input:run});
      if (run.includes(' -t "$IMAGE:latest"')) assert.equal(name,'latest');
    }
  }
  // A checkout without submodules still checks the complete publishing workflow.
  if (!existsSync(join(root, 'services/relay/Dockerfile'))) {
    const entry = execFileSync('git', ['ls-tree','HEAD','services/relay'], { cwd:root, encoding:'utf8' });
    assert.match(entry, /^160000 commit [a-f0-9]{40}\tservices\/relay\s*$/);
    return;
  }
  const dockerfile = read('services/relay/Dockerfile');
  assert.match(dockerfile,/ARG PROGRAM_SOURCE=build[\s\S]+FROM scratch AS prebuilt\s+COPY out \/out\s+FROM \$\{PROGRAM_SOURCE\} AS program/);
  assert.match(dockerfile,/FROM debian:[^\n]+\nRUN .*ca-certificates curl[\s\S]+COPY --from=program \/out\/ghost-relay \/app\/ghost-relay[\s\S]+USER 65532:65532/);
  assert.match(read('services/relay/deploy/compose.yaml'),/image: \$\{UPLINK_RELAY_IMAGE/);
});

test('build and badge jobs run from trusted refs and avoid workflow completion payloads', () => {
  const get = name => workflows['tool/ci/messaging-' + name + '.yml'];
  const events = workflow => workflow.on ?? workflow.true; // YAML 1.1 parses on as true.
  for (const name of ['builds', 'badges']) {
    const workflow = get(name);
    assert.equal('workflow_run' in events(workflow), false);
    assert.ok('workflow_dispatch' in events(workflow));
    assert.ok(events(workflow).schedule.length);
    assert.doesNotMatch(JSON.stringify(workflow), /workflow_run|GITHUB_ENV/);
  }
  assert.deepEqual(events(get('builds')).push.branches, ['main', 'ci-builds-trial']);
  assert.equal(get('builds').env.COMMIT, '${{ github.sha }}');
  const open = Object.values(get('builds').jobs).flatMap(job => job.steps)
    .filter(step => step.run?.includes('builds/open-web.mjs'));
  assert.equal(open.length, 1);
  for (const step of open) assert.match(step.env.GHOST_PLAYWRIGHT, /runner\.temp/);
  assert.match(get('badges').jobs.draw.if, /refs\/heads\/ci-badges-/);
  for (const name of ['tests', 'quality', 'builds', 'e2e', 'security']) {
    const publish = Object.values(get(name).jobs).find(job => job.permissions?.contents === 'write');
    const draw = publish.steps.at(-1);
    assert.equal(draw.run, 'bash tool/ci/ci-badges.sh');
    assert.match(draw.if, /github\.ref == 'refs\/heads\/main'/);
    assert.match(draw.if, /github\.repository == 'InfamousVague\/glyph'/);
  }
});

test('live release checks do not restore shared dependency caches', () => {
  const {steps} = workflows['.github/workflows/live-relays.yml'].jobs.fleet;
  const flutter = steps.find(s => s.uses?.startsWith('subosito/flutter-action@'));
  const node = steps.find(s => s.uses?.startsWith('actions/setup-node@'));
  assert.equal(flutter.with.cache, false);
  assert.equal(node.with['package-manager-cache'], false);
  assert.ok(!node.with.cache);
  assert.ok(!steps.some(s => s.uses?.startsWith('actions/cache')));
  assert.ok(steps.some(s => s.run === 'flutter pub get --enforce-lockfile'));
  assert.ok(steps.some(s => s.run === 'npm ci --ignore-scripts'));
});

test('only the scoped report publisher writes to the live status branch', () => {
  const workflow = workflows['.github/workflows/live-relays.yml'];
  const {fleet, publish} = workflow.jobs;
  assert.deepEqual((workflow.on ?? workflow.true).release.types, ['published']);
  assert.deepEqual(fleet.permissions ?? workflow.permissions, {contents:'read'});
  assert.deepEqual(publish.permissions, {contents:'write'});
  assert.equal(publish.needs,'fleet');
  assert.match(publish.if,/!cancelled\(\).*needs\.fleet\.outputs\.report/);
  for (const job of [fleet, publish]) {
    assert.match(job.if,/github\.repository == 'UplinkMessenger\/Uplink'/);
    assert.match(job.if,/github\.event_name == 'release'.*refs\/tags\/v/);
    for (const step of job.steps) if (step.run) execFileSync('bash',['-n'],{input:step.run});
  }
  assert.equal(publish.steps[0].with.ref,'main');
  assert.equal(publish.steps[0].with['persist-credentials'],false);
  assert.equal(publish.steps.at(-1).run,'bash tool/ci/publish_readme.sh build/readme-status');
});

test('only trusted main workflow code can publish project graphics', () => {
  const workflow = workflows['.github/workflows/project-status.yml'];
  assert.deepEqual(Object.keys(workflow.on ?? workflow.true).sort(), ['schedule', 'workflow_dispatch']);
  const job = workflow.jobs.publish;
  assert.match(job.if, /github\.repository == 'UplinkMessenger\/Uplink' && github\.ref == 'refs\/heads\/main'/);
  assert.equal(job.steps[0].with['persist-credentials'], false);
  const artwork = job.steps.find(step => step.with?.repository === 'UplinkMessenger/website');
  assert.equal(artwork.with.ref, 'main');
  assert.equal(artwork.with.path, 'website');
  assert.equal(artwork.with['persist-credentials'], false);
  assert.equal(artwork.with['sparse-checkout'], '/public/tests/');
  assert.equal(job.steps.at(-1).run, 'bash tool/ci/publish_projects.sh');
  assert.match(read('tool/ci/publish_projects.sh'), /push origin HEAD:refs\/heads\/project-status/);
});
