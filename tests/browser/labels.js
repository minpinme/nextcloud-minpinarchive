// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later
// Run by run.js, signed in as alice. 85-labels.sh first takes every star and label off the message.
module.exports = async (page, B) => {
 // Clicks star, important and a tag in the browser, reloads, checks they survive; also bulk selection, search and shortcuts.
 const R=[]; const ok=(n,c,d='')=>R.push((c?'PASS ':'FAIL ')+n+(d?' ['+d+']':''));
 const req=[]; page.on('response',r=>{const u=r.url(); if(/flags|\/tags\/|outbox|drafts|api\/messages\/\d+$/.test(u)&&r.request().method()!='GET') req.push(r.request().method()+' '+u.replace(/.*api/,'')+' '+r.status())});
 const row=()=>page.locator('.list-item').filter({hasText:'Quarterly pangolin'}).first();
 const menu=async()=>{await row().hover(); await page.waitForTimeout(300); await row().locator('button[aria-haspopup], .action-item button').last().click({timeout:5000}); await page.waitForTimeout(600);};
 const open=async()=>{await page.goto(B+'/apps/mail/'); await page.waitForURL(/\/box\/\d+/,{timeout:20000}); await row().waitFor({timeout:15000}); await page.waitForTimeout(1500);};
 const hit=async(icon)=>{const l=page.locator('.v-popper__popper li.action:has(.'+icon+') button, .v-popper__popper button:has(.'+icon+')'); if(!await l.count()) {R.push('INFO no menu item '+icon); return;} await l.first().click({timeout:4000}); await page.waitForTimeout(1500);};
 await open();
 for (const i of ['star-outline-icon','label-variant-outline-icon','tag-outline-icon']) { await menu().catch(e=>R.push('INFO menu '+String(e).slice(0,90))); await hit(i).catch(e=>R.push('INFO '+i+' '+String(e).slice(0,90))); if(i!='tag-outline-icon') await page.keyboard.press('Escape'); }
 const work=page.locator('.modal-container').getByText('Work',{exact:true}).first(); await work.click({timeout:4000}).catch(e=>R.push('INFO set tag '+String(e).slice(0,90))); await page.waitForTimeout(1500); await page.keyboard.press('Escape');
 R.push('INFO requests: '+req.join('; '));
 await open(); const cls=await row().evaluate(e=>[...new Set([...e.querySelectorAll('.material-design-icon,[class*=star],[class*=important],[class*=tag]')].map(x=>String(x.className.baseVal??x.className)))].join('|').slice(0,400)); const txt=(await row().innerText()).replace(/\s+/g,' ');
 ok('star survives reload',/\bstar-icon|star-icon-style|icon-important|starred/.test(cls),cls); ok('tag Work shown after reload',/Work/.test(txt),txt.slice(0,120));
 const n0=req.length; await page.keyboard.press('c'); await page.waitForTimeout(1000); const comp=await page.evaluate(()=>[...document.querySelectorAll('[class*=composer],[role=dialog],.modal-container')].filter(e=>e.offsetParent||e.getClientRects().length).map(e=>e.className).join('|')); ok('shortcut c opens no composer',comp=='',comp.slice(0,200));
 await row().click(); await page.waitForTimeout(2500); await page.keyboard.press('Delete'); await page.waitForTimeout(1500); ok('Delete key sends nothing',!req.slice(n0).some(x=>x.startsWith('DELETE')),req.slice(n0).join(';'));
 const shown=()=>page.locator('.list-item').evaluateAll(a=>a.filter(e=>e.getClientRects().length).map(e=>e.innerText.replace(/\s+/g,' ').slice(0,45)));
 await open(); const ph=page.getByPlaceholder('Search in folder'); await ph.fill('pangolin'); await ph.press('Enter'); await page.waitForTimeout(5000); const f=await shown(); ok('search finds the one message',f.length==1&&/pangolin/.test(f[0]),f.join('|'));
 await open(); const rows=page.locator('.list-item:visible'); await rows.nth(1).click({modifiers:['Control'],timeout:5000}); await rows.nth(3).click({modifiers:['Shift'],timeout:5000}); await page.waitForTimeout(1000);
 const bar=await page.evaluate(()=>[...document.querySelectorAll('.multiselect-header .material-design-icon')].filter(e=>e.getClientRects().length).map(e=>e.className.replace('material-design-icon ',''))); ok('bulk bar shows no refused action',bar.length>0&&!bar.some(x=>/trash|open-in|octagon|share/.test(x)),bar.join(','));
 return R.join('\n');
};
