import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const corsHeaders={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
const json=(status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers:{...corsHeaders,"Content-Type":"application/json"}});
function validImageSignature(bytes:Uint8Array,mime:string){
 if(mime==="image/jpeg")return bytes.length>3&&bytes[0]===0xff&&bytes[1]===0xd8&&bytes[2]===0xff;
 if(mime==="image/png")return bytes.length>8&&bytes[0]===0x89&&bytes[1]===0x50&&bytes[2]===0x4e&&bytes[3]===0x47&&bytes[4]===0x0d&&bytes[5]===0x0a&&bytes[6]===0x1a&&bytes[7]===0x0a;
 if(mime==="image/webp")return bytes.length>12&&String.fromCharCode(...bytes.slice(0,4))==="RIFF"&&String.fromCharCode(...bytes.slice(8,12))==="WEBP";
 return false;
}
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:corsHeaders});
 if(req.method!=="POST")return json(405,{error:"Method not allowed."});
 const url=Deno.env.get("SUPABASE_URL")!,anonKey=Deno.env.get("SUPABASE_ANON_KEY")!,serviceKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
 const authorization=req.headers.get("Authorization")||"";
 if(!authorization.startsWith("Bearer "))return json(401,{error:"Sign in before submitting proof."});
 const userClient=createClient(url,anonKey,{global:{headers:{Authorization:authorization}},auth:{persistSession:false,autoRefreshToken:false}});
 const {data:userData,error:userError}=await userClient.auth.getUser();
 if(userError||!userData.user)return json(401,{error:"Your session could not be verified. Sign in again."});
 const userId=userData.user.id;
 let body:Record<string,unknown>;try{body=await req.json();}catch{return json(400,{error:"Invalid submission details."});}
 const campaignId=String(body.campaign_id||""),path=String(body.proof_image_path||""),handle=String(body.member_social_handle||"").trim(),note=String(body.proof_note||"").trim(),proofUrl=String(body.proof_url||"").trim()||null;
 if(!/^[0-9a-f-]{36}$/i.test(campaignId)||!handle||handle.length<2||handle.length>80)return json(400,{error:"Enter your social username and choose a valid campaign."});
 const parts=path.split("/");
 if(parts.length!==3||parts[0]!==userId||parts[1]!==campaignId||!/^[a-zA-Z0-9_-]+\.(jpg|jpeg|png|webp)$/i.test(parts[2]))return json(403,{error:"The screenshot path does not belong to your account and selected campaign."});
 if(note.length>2000||(proofUrl&&(proofUrl.length>2048||!/^https:\/\//i.test(proofUrl))))return json(400,{error:"Check the optional note and HTTPS proof link."});
 const admin=createClient(url,serviceKey,{auth:{persistSession:false,autoRefreshToken:false}});
 const {data:file,error:downloadError}=await admin.storage.from("social-reward-proofs").download(path);
 if(downloadError||!file)return json(400,{error:"The uploaded screenshot could not be found."});
 const mime=String(file.type||"").toLowerCase(),bytes=new Uint8Array(await file.arrayBuffer());
 if(file.size<=0||file.size>5*1024*1024||!validImageSignature(bytes,mime)){
  await admin.storage.from("social-reward-proofs").remove([path]);
  return json(400,{error:"Screenshot must be a valid JPG, PNG or WebP image no larger than 5MB."});
 }
 const digest=await crypto.subtle.digest("SHA-256",bytes),hash=Array.from(new Uint8Array(digest)).map(b=>b.toString(16).padStart(2,"0")).join("");
 const {data,error}=await admin.rpc("submit_social_reward_task_with_proof",{p_member_id:userId,p_campaign_id:campaignId,p_member_social_handle:handle,p_proof_note:note||null,p_proof_url:proofUrl,p_proof_image_path:path,p_proof_image_sha256:hash});
 if(error){await admin.storage.from("social-reward-proofs").remove([path]);return json(400,{error:error.message||"The task could not be submitted."});}
 return json(200,{...data,proof_image_sha256:hash});
});
