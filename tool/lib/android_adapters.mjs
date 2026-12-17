// Native-only APKs are installed by Android. No activity, service, network
// permission or automatic start. The main app verifies the signer and version.
import { execFileSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { basename, join } from 'node:path';

export function buildAdapter({ sdk, buildTool, packageName, version, name, folder, target, signing, certificate }) {
  if (!/^[a-z]+$/.test(name) || !Number.isSafeInteger(version) || version < 1) throw Error('Invalid adapter name or version');
  const leaf = name === 'tdjson' ? 'libtdjson.so' : `lib${name}sidecar.so`;
  mkdirSync(target, {recursive:true});
  const dir = mkdtempSync(join(target,'.work-'));
  const native = join(dir,'lib/arm64-v8a');
  mkdirSync(native, {recursive:true});
  for (const file of [leaf, 'libc++_shared.so']) {
    const src = join(folder,file);
    if (file!==leaf && !existsSync(src)) continue;
    const header = readFileSync(src).subarray(0,20);
    if (header.readUInt32BE(0)!==0x7f454c46 || header.readUInt16LE(18)!==183) throw Error(`${basename(src)} is not an ARM64 library`);
    copyFileSync(src,join(native,file));
  }
  const run=(file,args,env=process.env)=>execFileSync(file,args,{cwd:dir,env,encoding:'utf8'});
  writeFileSync(join(dir,'AndroidManifest.xml'),`<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="${packageName}.adapter.${name}" android:versionCode="${version}" android:versionName="${version}">
    <uses-sdk android:minSdkVersion="29" android:targetSdkVersion="36"/>
    <application android:hasCode="false" android:extractNativeLibs="true" android:allowBackup="false" android:label="Uplink · ${name}"/>
  </manifest>`);
  run(buildTool('aapt2'),['link','-I',join(sdk,'platforms/android-36/android.jar'),'--manifest','AndroidManifest.xml','-o','base.apk']);
  run('zip',['-q','-r','base.apk','lib']);
  run(buildTool('zipalign'),['-f','-P','16','4','base.apk','aligned.apk']);
  if(!signing && !certificate) return join(dir,'aligned.apk'); // local packaging tests
  const keys=Object.fromEntries(readFileSync(signing,'utf8').split(/\r?\n/).filter(s=>s.includes('=')).map(s=>[s.slice(0,s.indexOf('=')),s.slice(s.indexOf('=')+1)]));
  const file=join(target,`${name}.apk`);
  run(buildTool('apksigner'),['sign','--ks',keys.storeFile,'--ks-key-alias',keys.keyAlias,
    '--ks-pass','env:UPLINK_STORE','--key-pass','env:UPLINK_KEY','--out',file,'aligned.apk'],
    {...process.env,UPLINK_STORE:keys.storePassword,UPLINK_KEY:keys.keyPassword});
  const report=run(buildTool('apksigner'),['verify','--print-certs',file]);
  if(!certificate || !report.toLowerCase().includes('certificate sha-256 digest: '+certificate)) throw Error('Wrong adapter signing certificate');
  return file;
}
