// Build separately from release builds and from the interactive Studio.
import {copyFileSync,existsSync,mkdirSync,readFileSync,readdirSync,symlinkSync,writeFileSync} from 'node:fs';
import {execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {join} from 'node:path';

const here=fileURLToPath(new URL('.',import.meta.url));
const root=join(here,'../../../../..'),out=join(root,'build/orbit-tour'),project=join(out,'project');
for(const folder of ['.dart_tool','web','studio_assets'])mkdirSync(join(project,folder),{recursive:true});
for(const dir of ['lib','test','packages','assets','shaders','relay']){
  if(!existsSync(join(project,dir)))symlinkSync(join(root,dir),join(project,dir),'dir');
}
for(const name of ['pubspec.lock','.dart_tool/package_config.json','.dart_tool/package_graph.json','.dart_tool/version']){
  if(existsSync(join(root,name)))copyFileSync(join(root,name),join(project,name));
}
const pub=readFileSync(join(root,'pubspec.yaml'),'utf8');
writeFileSync(join(project,'pubspec.yaml'),pub.replace('  assets:\n','  assets:\n    - studio_assets/images.json\n'));
const images={cover:readFileSync(join(here,'../public/art/aurora.webp'),'base64')};
const faces=join(root,'tool/design-studio/faces');
for(const face of readdirSync(faces).filter(f=>f.endsWith('.jpg')))images[face.slice(0,-4)]=readFileSync(join(faces,face),'base64');
writeFileSync(join(project,'studio_assets/images.json'),JSON.stringify(images));
copyFileSync(join(here,'index.html'),join(project,'web/index.html'));
writeFileSync(join(project,'web/flutter_bootstrap.js'),"{{flutter_js}}\n{{flutter_build_config}}\n_flutter.loader.load({config:{canvasKitBaseUrl:'/design/app/canvaskit/'}});\n");
execFileSync('flutter',['build','web','--no-pub','--release','--no-web-resources-cdn','--no-wasm-dry-run','--no-tree-shake-icons','-t','test/studio/website.dart','-o',join(out,'web')],{cwd:project,stdio:'inherit'});
