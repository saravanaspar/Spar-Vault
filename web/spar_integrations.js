'use strict';
window.sparSaveMasterKey=async(input,canSave)=>{
  const bytes=new Uint8Array(input);
  try{
    if(bytes.length>512||!/^[0-9a-f]{64}$/i.test(new TextDecoder('utf-8',{fatal:true}).decode(bytes).replace(/[\s-]/g,'')))throw Error('Invalid key file');
    if(!canSave())return 'cancelled';
    if(typeof window.showDirectoryPicker!=='function'){
      const url=URL.createObjectURL(new Blob([bytes],{type:'text/plain'}));
      try{const link=document.createElement('a');link.href=url;link.download='spar-vault-master-key.txt';link.click();}
      finally{URL.revokeObjectURL(url);}
      return 'download';
    }
    let folder;
    try{folder=await window.showDirectoryPicker({mode:'readwrite',id:'spar-secure-key'});}
    catch(error){if(error.name==='AbortError')return 'cancelled';throw error;}
    if(!canSave())return 'cancelled';
    const file=await folder.getFileHandle('spar-vault-master-key.txt',{create:true});
    const writer=await file.createWritable();
    try{await writer.write(bytes);await writer.close();}
    catch(error){await writer.abort().catch(()=>{});throw error;}
    return 'saved';
  }finally{bytes.fill(0);}
};
// This store contains encrypted snapshots and a granted directory handle only.
const backupDB = () => new Promise((resolve,reject) => {
  const r=indexedDB.open('spar-backups-v1',1);
  r.onupgradeneeded=()=>{r.result.createObjectStore('settings');r.result.createObjectStore('copies');};
  r.onsuccess=()=>resolve(r.result);r.onerror=()=>reject(Error('Backup storage unavailable'));
});
const backupTx = async (store,mode,work) => {
  const db=await backupDB();
  return new Promise((resolve,reject)=>{const tx=db.transaction(store,mode);let result;work(tx.objectStore(store),v=>{result=v;});tx.oncomplete=()=>{db.close();resolve(result);};tx.onerror=tx.onabort=()=>{db.close();reject(Error('Backup storage failed'));};});
};
window.sparBackupChoose=async()=>{
  if(typeof window.showDirectoryPicker==='function'){
    const handle=await window.showDirectoryPicker({mode:'readwrite',id:'spar-encrypted-backups'});
    await backupTx('settings','readwrite',(s)=>s.put(handle,'directory'));
    return 'browser-directory';
  }
  return 'browser-storage'; // UI requires an explicit warning and manual export.
};
// Updates come from the site itself. version.json is never cached.
window.sparUpdateCheck=async()=>{
  const response=await fetch('version.json',{cache:'no-store'});
  if(!response.ok)throw Error('Version unavailable');
  const {version,build_number:build}=await response.json();
  if(!/^[0-9.]+$/.test(version)||!/^[0-9]+$/.test(build))throw Error('Version unavailable');
  return version+'+'+build;
};
window.sparUpdateApply=async()=>{
  const registration=await navigator.serviceWorker?.getRegistration();
  if(registration){
    await registration.update();
    const worker=registration.installing||registration.waiting;
    // Reloading earlier would open the old version from the cache again.
    if(worker)await new Promise((done,failed)=>{
      const check=()=>{if(worker.state==='activated')done();else if(worker.state==='redundant')failed(Error('Update failed'));};
      worker.addEventListener('statechange',check);check();
    });
  }
  location.reload();
};
// Copies in the owner's Cloudflare storage, see hosting/worker.mjs. Only hosts
// that have it say so in host.json.
const cloudRequest=async(code,path='',options={})=>{
  if(!/^[A-Z2-7]{20}$/.test(code))throw Error('Invalid backup code');
  const response=await fetch('backup/'+path,{...options,cache:'no-store',headers:{authorization:'Bearer '+code}});
  if(!response.ok&&response.status!==401)throw Error('Cloud backup unavailable');
  return response;
};
// Asked while the app still loads, so the first page does not move later.
const cloudSupport=typeof fetch!=='function'?Promise.resolve(false):fetch('host.json',{cache:'no-store'})
  .then(response=>response.json()).then(host=>host.cloudBackup===true).catch(()=>false);
window.sparCloudAvailable=()=>cloudSupport;
window.sparCloudList=async(code)=>{
  const response=await cloudRequest(code);
  return response.status===401?'denied':JSON.stringify((await response.json()).copies);
};
window.sparCloudRead=async(code,name)=>{
  if(!/^[a-f0-9]{32}\/[0-9]{13}-[0-9]{1,16}\.svlt$/.test(name))throw Error('Invalid copy');
  const response=await cloudRequest(code,name);
  if(!response.ok)throw Error('Cloud backup unavailable');
  return response.text();
};
window.sparCloudTrim=async(code,id)=>{
  if(!/^[a-f0-9]{32}$/.test(id)||!(await cloudRequest(code,id,{method:'DELETE'})).ok)throw Error('Cloud backup unavailable');
};
const BROWSER_COPIES=3; // They share the vault's own storage, so more would only fill it.
let sparLastBackupTs=0;
window.sparBackupWrite=async(directory,snapshot,id)=>{
  if(!/^[a-f0-9]{32}$/.test(id)||typeof snapshot!=='string'||snapshot.length>33554432)throw Error('Invalid encrypted backup');
  const prefix=`spar-auto-${id}-`;
  const ts=Math.max(Date.now(),sparLastBackupTs+1);sparLastBackupTs=ts;
  const name=`${prefix}${ts.toString().padStart(16,'0')}-${crypto.randomUUID()}.svlt`;
  if(directory==='browser-directory'){
    const handle=await backupTx('settings','readonly',(s,set)=>{const r=s.get('directory');r.onsuccess=()=>set(r.result);});
    if(!handle||await handle.queryPermission({mode:'readwrite'})!=='granted')throw Error('Select the backup folder again to grant access');
    // Only .json files that this app named are automatic copies. The secure key,
    // exported .svlt files and everything else in the folder are never deleted.
    const names=[];for await(const [n,h] of handle.entries()){if(h.kind==='file'&&n.startsWith(prefix)&&/^spar-auto-[a-f0-9]{32}-[0-9]{16}-[a-f0-9-]{36}\.svlt\.json$/.test(n))names.push(n);}
    names.sort().reverse();
    if(names.length>0){
      const latest=await(await(await handle.getFileHandle(names[0])).getFile()).text().catch(()=>null);
      if(latest===snapshot){for(const n of names.slice(7))await handle.removeEntry(n);return;}
    }
    const fileName=name+'.json';
    const file=await handle.getFileHandle(fileName,{create:true});const writer=await file.createWritable();
    try{await writer.write(new Blob([snapshot],{type:'application/json'}));await writer.close();}catch(e){await writer.abort().catch(()=>{});throw e;}
    names.push(fileName);names.sort().reverse();
    for(const n of names.slice(7))await handle.removeEntry(n);
  }else if(directory==='browser-storage'){
    await backupTx('copies','readwrite',(s)=>{
      const r=s.getAllKeys();
      r.onsuccess=()=>{
        const keys=r.result.filter(k=>typeof k==='string'&&k.startsWith(prefix)).sort().reverse();
        if(keys.length>0){
          const latestReq=s.get(keys[0]);
          latestReq.onsuccess=()=>{
            if(latestReq.result===snapshot){keys.slice(BROWSER_COPIES).forEach(k=>s.delete(k));return;}
            s.put(snapshot,name);
            [name,...keys].sort().reverse().slice(BROWSER_COPIES).forEach(k=>s.delete(k));
          };
        }else{
          s.put(snapshot,name);
        }
      };
    });
  }else if(directory.startsWith('cloud:')){
    if(!(await cloudRequest(directory.slice(6),id,{method:'PUT',body:snapshot})).ok)throw Error('Cloud backup unavailable');
    // The cloud copy is safe now, so this browser does not need its own.
    await backupTx('copies','readwrite',(s)=>{const r=s.getAllKeys();r.onsuccess=()=>r.result.filter(k=>typeof k==='string'&&k.startsWith(prefix)).forEach(k=>s.delete(k));});
  }else throw Error('Choose a backup location first');
};
window.sparBackupList=async(id)=>{
  if(!/^[a-f0-9]{32}$/.test(id))throw Error('Invalid vault');
  const keys=await backupTx('copies','readonly',(s,set)=>{const r=s.getAllKeys();r.onsuccess=()=>set(r.result);});
  return JSON.stringify(keys.filter(k=>typeof k==='string'&&k.startsWith(`spar-auto-${id}-`)).sort().reverse());
};
window.sparBackupRead=async(name)=>{
  if(typeof name!=='string'||name.length>160)throw Error('Invalid copy');
  const value=await backupTx('copies','readonly',(s,set)=>{const r=s.get(name);r.onsuccess=()=>set(r.result);});
  if(typeof value!=='string')throw Error('Copy unavailable');return value;
};
