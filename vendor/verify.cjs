const fs=require('fs'),path=require('path'),crypto=require('crypto')
const manifest={}
for(const folder of ['baileys','pymax']){
 const root=path.join(__dirname,folder)
 for(const rel of fs.readdirSync(root,{recursive:true}).sort()){
 if(rel.split(path.sep).includes('__pycache__')||rel.endsWith('.pyc'))continue
 const file=path.join(root,rel)
 if(!fs.lstatSync(file).isFile())continue
 manifest[folder+'/'+rel.split(path.sep).join('/')]=crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex')
 }
}
const target=path.join(__dirname,'sha256.json')
if(process.argv.includes('--record'))fs.writeFileSync(target,JSON.stringify(manifest,null,2)+'\n')
const expected=JSON.parse(fs.readFileSync(target,'utf8'))
for(const key of new Set([...Object.keys(manifest),...Object.keys(expected)])){
 if(expected[key]!==manifest[key])throw Error('Review vendor change: '+key)
}
console.log('Checked local protocol sources:',Object.keys(manifest).length)