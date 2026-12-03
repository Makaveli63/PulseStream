const {chromium}=require('playwright');const fs=require('fs');
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1024,height:1024},deviceScaleFactor:2});
for(const f of process.argv.slice(2)){const svg=fs.readFileSync(f,'utf8');
await p.setContent(`<html><body style="margin:0;background:transparent">${svg}</body></html>`);await p.waitForTimeout(300);
await p.locator('svg').first().screenshot({path:f.replace('.svg','.png'),omitBackground:true});}
await b.close();})();
