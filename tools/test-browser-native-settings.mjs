import assert from "node:assert/strict";
import { chromium } from "playwright-core";
import { execFileSync } from "node:child_process";
import { mkdtemp, rm, mkdir, writeFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { tmpdir } from "node:os";
const dir=await mkdtemp(join(tmpdir(),"kd-native-prefs-"));
const extension=join(dir,"extension");
execFileSync("unzip",["-q",resolve(process.argv[2]),"-d",extension]);
const profile=join(dir,"profile");
if (process.argv.includes("--initially-disabled")) {
  await mkdir(join(profile,"Default"),{recursive:true});
  await writeFile(join(profile,"Default","Preferences"),JSON.stringify({credentials_enable_service:false}));
}
const launch=()=>chromium.launchPersistentContext(profile,{
  executablePath:process.env.KD_CHROMIUM,headless:true,chromiumSandbox:true,
  args:["--load-extension="+extension,"--disable-extensions-except="+extension]
});
let context=await launch();
async function openPopup() {
  const sw=context.serviceWorkers()[0] || await context.waitForEvent("serviceworker",{timeout:10000});
  const page=await context.newPage();
  await page.goto(new URL("popup.html",sw.url()).href);
  return {sw,page};
}
try {
  let {sw,page}=await openPopup();
  const prefs=()=>sw.evaluate(async()=>{
    const {translationServiceEnabled:translation,passwordSavingEnabled:password}=chrome.privacy.services;
    const state=async s=>{const {value,levelOfControl}=await s.get({});return {value,levelOfControl};};
    return {translation:await state(translation),password:await state(password)};
  });
  const original=await prefs();
  if (process.argv.includes("--initially-disabled")) assert.equal(original.password.value,false);
  const overridden={value:false,levelOfControl:"controlled_by_this_extension"};
  const wait=async expected=>{
    for(let i=0;i<65;i++) {
      if(JSON.stringify(await prefs())===JSON.stringify(expected)) return;
      await page.waitForTimeout(100);
    }
    assert.deepEqual(await prefs(),expected);
  };
  let translate=page.locator("#browserTranslation"), password=page.locator("#browserSavePassword");
  await translate.waitFor({state:"visible",timeout:12000});
  assert.equal(await translate.isChecked(),false);
  assert.equal(await password.isChecked(),false);
  await translate.check();await wait({...original,translation:overridden});
  await password.check();await wait({translation:overridden,password:overridden});
  await translate.uncheck();await wait({...original,password:overridden});
  await context.close();
  context=await launch();
  ({sw,page}=await openPopup());
  translate=page.locator("#browserTranslation"); password=page.locator("#browserSavePassword");
  await password.waitFor({state:"visible"});
  assert.equal(await password.isChecked(),true);
  assert.equal(await translate.isChecked(),false);
  for (const mode of ["shadow","off","auto"]) {
    await page.locator("#mode").selectOption(mode);
    await wait(mode==="auto"?{...original,password:overridden}:original);
  }
  await password.uncheck();await wait(original);
  console.log("PASS browser-owned translation/password settings, independent switches, persisted selection, pause and underlying preferences restored.",JSON.stringify(original));
} finally {await context.close();await rm(dir,{recursive:true,force:true});}
