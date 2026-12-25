#!/usr/bin/env node
// Checks that this checkout is clean and is the commit on GitHub's main, as every release needs. Despite its name, it
// publishes nothing. Run with node tool/release/publish-source.mjs.
// Historical command kept for release automation. All checks are read-only.
import {fileURLToPath} from 'node:url';
import {verifyReleaseSource} from '../lib/release_source.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
console.log('Verified public source', verifyReleaseSource(root));
