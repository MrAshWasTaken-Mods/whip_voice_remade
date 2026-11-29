import fs from 'node:fs/promises';

const rawVersion = process.env.TGT_RELEASE_VERSION;
if (!rawVersion) {
  console.error('Missing TGT_RELEASE_VERSION environment variable');
  process.exit(1);
}

const cleanVersion = rawVersion.replace(/^v/, '').trim();
if (!/^\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?$/.test(cleanVersion)) {
  console.error(`Invalid semantic version "${rawVersion}". Expected format: vX.Y.Z or X.Y.Z`);
  process.exit(1);
}

const manifestPath = './fxmanifest.lua';
const manifest = await fs.readFile(manifestPath, 'utf8');
const updated = manifest.replace(/^version\s+['"][^'"]*['"]/m, `version '${cleanVersion}'`);

if (manifest === updated && !manifest.includes(`version '${cleanVersion}'`)) {
  console.error('Could not find version line in fxmanifest.lua');
  process.exit(1);
}

await fs.writeFile(manifestPath, updated, 'utf8');
console.log(`Updated fxmanifest.lua version to ${cleanVersion}`);
