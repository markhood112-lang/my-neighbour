import { createClient } from "npm:@supabase/supabase-js@2";

const origins = new Set(["https://my-neighbour.pages.dev","https://markhood112-lang.github.io"]);
function cors(req:Request){const origin=req.headers.get("Origin")||"";return {"Access-Control-Allow-Origin":origins.has(origin)?origin:"https://my-neighbour.pages.dev","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS","Vary":"Origin"};}
function reply(req:Request,body:unknown,status=200){return new Response(JSON.stringify(body),{status,headers:{...cors(req),"Content-Type":"application/json"}});}
function key(legacy:string,modern:string){const v=Deno.env.get(legacy);if(v)return v;const raw=Deno.env.get(modern);if(!raw)return null;try{return JSON.parse(raw).default||null;}catch{return raw;}}
function phoneEmail(value:unknown){let d=String(value||"").replace(/\D/g,"");if(d.startsWith("00"))d=d.slice(2);if(d.startsWith("234"))d=d.slice(3);if(d.startsWith("0"))d=d.slice(1);return /^[789]\d{9}$/.test(d)?"234"+d+"@my-neighbour.app":null;}
const questions=new Set(["mother_first_name","first_school","town_of_birth","favourite_food"]);
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors(req)});
 if(req.method!=="POST")return reply(req,{error:"Method not allowed."},405);
 const url=Deno.env.get("SUPABASE_URL"),anon=key("SUPABASE_ANON_KEY","SUPABASE_PUBLISHABLE_KEYS"),secret=key("SUPABASE_SERVICE_ROLE_KEY","SUPABASE_SECRET_KEYS");
 if(!url||!anon||!secret)return reply(req,{error:"Account security is not configured on the server."},500);
 let b:Record<string,unknown>;try{b=await req.json();}catch{return reply(req,{error:"Invalid request."},400);}
 const admin=createClient(url,secret,{auth:{persistSession:false,autoRefreshToken:false}});
 const action=String(b.action||"");
 async function signedUser(){const h=req.headers.get("Authorization")||"";if(!h.startsWith("Bearer "))return null;const client=createClient(url!,anon!,{auth:{persistSession:false,autoRefreshToken:false}});const {data,error}=await client.auth.getUser(h.slice(7));return error||!data.user?null:data.user;}
 if(action==="status"||action==="save"){
  const user=await signedUser();if(!user)return reply(req,{error:"Your session is invalid. Please sign in again."},401);
  if(action==="status"){const {data,error}=await admin.rpc("mn_security_question_status",{p_user_id:user.id});if(error)return reply(req,{error:"Could not check account security status."},500);return reply(req,{hasSecurityQuestion:data===true});}
  const q=String(b.question_key||""),a=String(b.answer||"").trim().toLowerCase();
  if(!questions.has(q)||a.length<2||a.length>100)return reply(req,{error:"Choose a security question and enter an answer of 2 to 100 characters."},400);
  const {error}=await admin.rpc("mn_security_question_save",{p_user_id:user.id,p_question_key:q,p_answer:a});
  if(error)return reply(req,{error:"Your security question could not be saved."},500);return reply(req,{success:true});
 }
 if(action==="question"){
  const email=phoneEmail(b.phone);if(!email)return reply(req,{error:"Enter a valid Nigerian phone number."},400);
  const {data,error}=await admin.rpc("mn_security_question_lookup",{p_email:email});
  if(error)return reply(req,{error:"Could not retrieve the security question."},500);
  if(!data||!questions.has(String(data)))return reply(req,{error:"No security question is available for this account. If this is your account, contact MY Neighbour support."},404);
  return reply(req,{question_key:data});
 }
 if(action==="reset"){
  const email=phoneEmail(b.phone),answer=String(b.answer||"").trim().toLowerCase(),password=String(b.password||"");
  if(!email)return reply(req,{error:"Enter a valid Nigerian phone number."},400);
  if(answer.length<2||answer.length>100)return reply(req,{error:"Enter your security answer."},400);
  if(password.length<8||password.length>128)return reply(req,{error:"Your new password must contain at least 8 characters."},400);
  const {data,error}=await admin.rpc("mn_security_question_verify",{p_email:email,p_answer:answer});
  if(error)return reply(req,{error:"Password recovery is temporarily unavailable."},500);
  const result=Array.isArray(data)?data[0]:data;
  if(result?.locked_until&&new Date(result.locked_until).getTime()>Date.now())return reply(req,{error:"Too many incorrect answers. Password recovery is locked for 30 minutes."},429);
  if(!result?.verified||!result?.user_id)return reply(req,{error:"The security answer is incorrect or this account is not enrolled."},400);
  const {error:updateError}=await admin.auth.admin.updateUserById(result.user_id,{password});
  if(updateError)return reply(req,{error:"The password could not be updated. Please try again."},500);
  return reply(req,{success:true});
 }
 return reply(req,{error:"Unsupported security action."},400);
});
