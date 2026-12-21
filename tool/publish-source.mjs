#!/usr/bin/env node
// Historical command kept for release automation. All checks are read-only.
import {fileURLToPath} from 'node:url';
import {verifyReleaseSource} from './lib/release_source.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
console.log('Verified public source', verifyReleaseSource(root));
