// record.mjs <modules.json> [app]: inside the container's copy only. Wraps each exported function named there so that every
// call made by their tests is written down: {fn, args, out | threw, test}. A function not found is said, never skipped in silence.
import fs from "node:fs";
const [, , list, app = "/app/"] = process.argv;
const head = `
import { appendFileSync as __a } from "node:fs";
const __v=(x,d=0)=>{ if(d>40) return {__deep:true}; if(x===undefined) return {__undefined:true}; if(x===null||typeof x==="string"||typeof x==="boolean") return x;
 if(typeof x==="number") return Number.isFinite(x)?x:{__number:String(x)}; if(typeof x==="bigint") return {__bigint:String(x)}; if(typeof x==="function") return {__function:true};
 if(x instanceof Date) return {__date:Number.isFinite(x.getTime())?x.toISOString():null}; if(x instanceof Set) return {__set:[...x].map(v=>__v(v,d+1))};
 if(x instanceof Map) return {__map:[...x].map(([k,v])=>[__v(k,d+1),__v(v,d+1)])}; if(x instanceof Error) return {__error:x.message, code:x.code??x.errorCode??null, status:x.status??null, name:x.name};
 if(x instanceof RegExp) return {__regexp:String(x)}; if(Array.isArray(x)) return x.map(v=>__v(v,d+1)); const o={}; for(const k of Object.keys(x)) o[k]=__v(x[k],d+1); return o; };
const __t=()=>globalThis.__vitest_worker__?.current?.fullTestName??globalThis.expect?.getState?.().currentTestName??null;
const __n=((globalThis as any).__judged ??= new Map<string,number>());
const __r=(fn,args,r)=>{ const p=process.env.JUDGE_REC; if(!p) return; const k=fn+"|"+__t(), n=(__n.get(k)??0)+1; __n.set(k,n); if(n>200) return; try{ __a(p, JSON.stringify({fn,args,...r,now:new Date().toISOString(),tz:process.env.TZ??null,
 file:(globalThis.__vitest_worker__?.filepath??"").replace(/^\\/app\\//,""), test:__t()})+"\\n"); }catch{} };
`;
let n = 0;
for (const [file, names] of Object.entries(JSON.parse(fs.readFileSync(list, "utf8")))) {
  if (!fs.existsSync(app + file)) { console.log("NOT THERE", file); continue; }
  let t = fs.readFileSync(app + file, "utf8"), tail = "";
  if (t.includes("const __r=(fn")) continue;
  for (const f of names) {
    const re = new RegExp("export (async )?function " + f + "(?=[<(])");
    if (!re.test(t)) { console.log("NOT A FUNCTION THERE", file + "#" + f); continue; }
    n++;
    t = t.replace(re, (m, as) => `${as ?? ""}function __o_${f}`);
    tail += `\nexport const ${f}: typeof __o_${f} = ((...a: any[]) => { const w=a.map((v)=>__v(v)); let o; try { o=(__o_${f} as any)(...a); } catch(e) { __r(${JSON.stringify(file + "#" + f)},w,{threw:__v(e)}); throw e; }
 if (o && typeof (o as any).then==="function") (o as any).then((v: any)=>__r(${JSON.stringify(file + "#" + f)},w,{out:__v(v)}),(e: any)=>__r(${JSON.stringify(file + "#" + f)},w,{threw:__v(e)})); else __r(${JSON.stringify(file + "#" + f)},w,{out:__v(o)}); return o; }) as any;\n`;
  }
  fs.writeFileSync(app + file, head + t + tail);
}
console.log("wrapped", n);
