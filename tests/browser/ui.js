// SPDX-FileCopyrightText: 2026 MinPin
// SPDX-License-Identifier: AGPL-3.0-or-later
// What a customer sees. Run by run.js, signed in as alice.
module.exports = async (page, B) => {
 const R=[];
 const ok=(n,c,d='')=>R.push((c?'PASS ':'FAIL ')+n+(d?' ['+d+']':''));
 const forb=new Set(); page.on('response',r=>{if(r.status()>=400) forb.add(r.status()+' '+r.request().method()+' '+r.url().replace(B,''))});
 const icons=()=>page.evaluate(()=>[...new Set([...document.querySelectorAll('button .material-design-icon, li.action .material-design-icon, [role=menuitem] .material-design-icon, a .material-design-icon')].filter(e=>e.offsetParent&&!e.closest('header')).map(e=>e.className.replace(/material-design-icon|navigation-account-header__chevron/g,'').trim()))]);
 const present=(sel)=>page.locator(sel).count();
 const BAD=['trash-can-outline-icon','archive-arrow-down-outline-icon','alert-octagon-outline-icon','reply-outline-icon','reply-all-outline-icon','share-outline-icon','alarm-icon','open-in-new-icon','cog-outline-icon','plus-icon','filter-outline-icon'];
 const clean=async n=>{const v=await icons(); const b=v.filter(x=>BAD.includes(x)); ok(n+': no refused action visible',b.length==0,b.join(',')||v.length+' icons'); return v;};
 await page.goto(B+'/apps/mail/'); await page.waitForURL(/\/box\/\d+/,{timeout:20000}).catch(()=>{}); await page.waitForTimeout(3000);
 ok('opens Inbox, not Priority inbox',/\/box\/\d+/.test(page.url()),page.url().replace(B,''));
 // The hidden controls must still be findable, or the selectors no longer match Mail's markup
 ok('selector still matches: New message',await present('.header > button:has(.plus-icon)')>0);
 ok('selector still matches: Mail settings',await present('.mail-settings__button')>0);
 ok('welcome text fits an archive',/read-only mail archive/.test(await page.locator('.no-message-selected__text').innerText()));
 ok('source code link offered',await page.locator('a.minpinarchive-source[href]').isVisible());
 ok('selector still matches: account menu',await present('.navigation-account-header .action-item')>0);
 await clean('list');
 const row=page.locator('.list-item').filter({hasText:'Quarterly pangolin'}).first();
 ok('message rows shown',await page.locator('.list-item').count()>5,String(await page.locator('.list-item').count()));
 await row.hover({timeout:5000}).catch(()=>{}); await page.waitForTimeout(400); await row.locator('button[aria-haspopup], .action-item button').last().click({timeout:5000}).catch(e=>R.push('INFO row menu: '+String(e).slice(0,80))); await page.waitForTimeout(700);
 const m=await clean('row menu'); ok('row menu offers star, tag',m.some(x=>/^star/.test(x))&&m.includes('tag-outline-icon'),m.join(',')); await page.keyboard.press('Escape');
 await page.locator('.list-item').filter({hasText:'With attachment'}).first().click({timeout:5000}).catch(e=>R.push('INFO open: '+String(e).slice(0,80))); await page.waitForTimeout(4000);
 await clean('message'); const body=await page.locator('#app-content-vue, .app-content').first().innerText(); ok('message body readable',/See the attached file/.test(body)||await page.getByText('See the attached file').count()>0);
 await page.locator('.envelope__header__actions button[aria-haspopup], .envelope__header .action-item button').last().click({timeout:5000}).catch(e=>R.push('INFO msg menu: '+String(e).slice(0,80))); await page.waitForTimeout(600); await clean('message menu');
 await page.locator('li.action:has(.dots-horizontal-icon) button').last().click({timeout:3000}).catch(()=>{}); await page.waitForTimeout(500); const mm=await clean('message menu, more'); ok('print and download offered',mm.includes('printer-outline-icon')&&mm.includes('tray-arrow-down-icon'),mm.join(',')); await page.keyboard.press('Escape');
 R.push('INFO refused requests: '+([...forb].join('; ')||'none')); return R.join('\n');
};
