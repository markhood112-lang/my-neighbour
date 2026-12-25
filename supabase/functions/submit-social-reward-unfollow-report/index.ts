import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
const cors = {"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
function response(body: unknown, status = 200) { return new Response(JSON.stringify(body), {status,headers:{...cors,"Content-Type":"application/json"}}); }
Deno.serve(async (req: Request) => {
 if(req.method==="OPTIONS") return new Response("ok",{headers:cors});
 if(req.method!=="POST") return response({error:"Method not allowed."},405);
 const url=Deno.env.get("SUPABASE_URL")!,anonKey=Deno.env.get("SUPABASE_ANON_KEY")!,serviceKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
 const authorization=req.headers.get("Authorization");
 if(!authorization?.startsWith("Bearer ")) return response({error:"Sign in before reporting a follow."},401);
 const caller=createClient(url,anonKey,{global:{headers:{Authorization:authorization}},auth:{persistSession:false}});
 const service=createClient(url,serviceKey,{auth:{persistSession:false}});
 const {data:authData,error:authError}=await caller.auth.getUser();
 if(authError||!authData.user) return response({error:"Your session could not be verified."},401);
 try {
  const form=await req.formData(),submissionId=String(form.get("submission_id")||""),reason=String(form.get("reason")||"").trim(),file=form.get("evidence");
  if(!submissionId||reason.length<5||reason.length>1000||!(file instanceof File)) return response({error:"Choose a task, enter a reason, and attach an evidence screenshot."},400);
  if(file.size<12||file.size>5*1024*1024) return response({error:"Evidence screenshot must be no larger than 5MB."},400);
  const {data:submission,error:submissionError}=await service.from("social_reward_submissions").select("id,campaign_id,member_id,status,reviewed_at").eq("id",submissionId).maybeSingle();
  if(submissionError||!submission||submission.status!=="approved"||!submission.reviewed_at) return response({error:"Only an approved task can be reported."},403);
  const {data:campaign,error:campaignError}=await service.from("social_reward_campaigns").select("id,advertiser_id").eq("id",submission.campaign_id).maybeSingle();
  if(campaignError||!campaign||campaign.advertiser_id!==authData.user.id||submission.member_id===authData.user.id) return response({error:"Only the advertiser who owns this campaign can report this task."},403);
  const reviewedAt=new Date(submission.reviewed_at).getTime();
  if(!Number.isFinite(reviewedAt)||Date.now()-reviewedAt>7*24*60*60*1000||reviewedAt>Date.now()) return response({error:"The seven-day report period has expired."},400);
  const bytes=new Uint8Array(await file.arrayBuffer()),jpeg=bytes[0]===255&&bytes[1]===216&&bytes[2]===255;
  const png=bytes[0]===137&&bytes[1]===80&&bytes[2]===78&&bytes[3]===71&&bytes[4]===13&&bytes[5]===10&&bytes[6]===26&&bytes[7]===10;
  const webp=String.fromCharCode(...bytes.slice(0,4))==="RIFF"&&String.fromCharCode(...bytes.slice(8,12))==="WEBP";
  if(!jpeg&&!png&&!webp) return response({error:"Evidence must be a real JPEG, PNG or WebP image."},400);
  const digest=await crypto.subtle.digest("SHA-256",bytes),hash=Array.from(new Uint8Array(digest)).map(b=>b.toString(16).padStart(2,"0")).join("");
  const extension=jpeg?"jpg":png?"png":"webp",path=\`\${authData.user.id}/\${submission.id}/\${crypto.randomUUID()}.\${extension}\`;
  const {error:uploadError}=await service.storage.from("social-reward-unfollow-evidence").upload(path,bytes,{contentType:jpeg?"image/jpeg":png?"image/png":"image/webp",upsert:false});
  if(uploadError) return response({error:"The evidence screenshot could not be stored securely."},500);
  const {data:report,error:reportError}=await caller.rpc("submit_social_reward_unfollow_report",{p_submission_id:submission.id,p_reason:reason,p_evidence_path:path,p_evidence_sha256:hash});
  if(reportError){await service.storage.from("social-reward-unfollow-evidence").remove([path]);return response({error:reportError.message||"The report could not be submitted."},400);}
  return response({report_id:report.report_id,status:report.status,evidence_sha256:hash});
 } catch(error) { return response({error:error instanceof Error?error.message:"Unexpected report submission error."},500); }
});