ALTER TABLE public.social_reward_campaigns
 DROP CONSTRAINT IF EXISTS social_reward_campaigns_platform_check;
ALTER TABLE public.social_reward_campaigns
 ADD CONSTRAINT social_reward_campaigns_platform_check
 CHECK (platform IN ('tiktok','instagram','facebook','youtube','whatsapp_channel'));

ALTER TABLE public.social_reward_campaigns
 DROP CONSTRAINT IF EXISTS social_reward_account_url_platform_check;
ALTER TABLE public.social_reward_campaigns
 ADD CONSTRAINT social_reward_account_url_platform_check CHECK (
  (platform='tiktok' AND account_url ~* '^https://([a-z0-9-]+[.])*tiktok[.]com(/|$)')
  OR (platform='instagram' AND account_url ~* '^https://([a-z0-9-]+[.])*instagram[.]com(/|$)')
  OR (platform='facebook' AND account_url ~* '^https://([a-z0-9-]+[.])*(facebook[.]com|fb[.]com)(/|$)')
  OR (platform='youtube' AND account_url ~* '^https://([a-z0-9-]+[.])*(youtube[.]com|youtu[.]be)(/|$)')
  OR (platform='whatsapp_channel' AND account_url ~* '^https://([a-z0-9-]+[.])*whatsapp[.]com/channel(/|$)')
 );

ALTER TABLE public.social_reward_campaigns
  ADD COLUMN IF NOT EXISTS post_url text,
  ADD COLUMN IF NOT EXISTS comment_instruction text;

ALTER TABLE public.social_reward_campaigns DROP CONSTRAINT IF EXISTS social_reward_campaigns_action_type_check;
ALTER TABLE public.social_reward_campaigns ADD CONSTRAINT social_reward_campaigns_action_type_check CHECK (action_type IN ('follow','like','comment'));
ALTER TABLE public.social_reward_campaigns DROP CONSTRAINT IF EXISTS social_reward_campaign_post_url_check;
ALTER TABLE public.social_reward_campaigns ADD CONSTRAINT social_reward_campaign_post_url_check CHECK (
 (action_type='follow' AND post_url IS NULL) OR
 (action_type IN ('like','comment') AND post_url ~* '^https://')
);
ALTER TABLE public.social_reward_campaigns DROP CONSTRAINT IF EXISTS social_reward_campaign_comment_instruction_check;
ALTER TABLE public.social_reward_campaigns ADD CONSTRAINT social_reward_campaign_comment_instruction_check CHECK (
 action_type='comment' OR comment_instruction IS NULL
);

CREATE OR REPLACE FUNCTION private.social_rewards_enforce_fixed_follow_rates()
RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $$
DECLARE v_advertiser_rate numeric; v_earner_rate numeric;
BEGIN
 IF NEW.platform NOT IN ('tiktok','instagram','facebook','youtube','whatsapp_channel') THEN
  RAISE EXCEPTION 'Choose one of the supported social media platforms.' USING errcode='22023';
 END IF;
 IF NEW.action_type NOT IN ('follow','like','comment') THEN
  RAISE EXCEPTION 'Choose Follow, Like or Comment.' USING errcode='22023';
 END IF;
 IF NEW.max_completions IS NULL OR NEW.max_completions NOT BETWEEN 1 AND 100000 THEN
  RAISE EXCEPTION 'The completion limit must be between 1 and 100,000.' USING errcode='22023';
 END IF;
 v_advertiser_rate:=CASE NEW.action_type WHEN 'follow' THEN 30 WHEN 'like' THEN 20 ELSE 50 END;
 v_earner_rate:=CASE NEW.action_type WHEN 'follow' THEN 15 WHEN 'like' THEN 10 ELSE 25 END;
 IF TG_OP='INSERT' THEN
  IF NEW.campaign_budget_ngn IS NULL OR NEW.campaign_budget_ngn<>NEW.max_completions::numeric*v_advertiser_rate THEN
   RAISE EXCEPTION 'Campaign budget does not match the fixed server-side action rate.' USING errcode='23514';
  END IF;
  NEW.reward_per_member_ngn:=v_earner_rate;
  NEW.platform_fee_ngn:=NEW.max_completions::numeric*(v_advertiser_rate-v_earner_rate);
 ELSE
  IF NEW.max_completions IS DISTINCT FROM OLD.max_completions OR NEW.campaign_budget_ngn IS DISTINCT FROM OLD.campaign_budget_ngn
   OR NEW.reward_per_member_ngn IS DISTINCT FROM OLD.reward_per_member_ngn OR NEW.platform_fee_ngn IS DISTINCT FROM OLD.platform_fee_ngn
   OR NEW.platform IS DISTINCT FROM OLD.platform OR NEW.action_type IS DISTINCT FROM OLD.action_type THEN
   RAISE EXCEPTION 'Campaign pricing, type and limits are locked after creation.' USING errcode='23514';
  END IF;
 END IF;
 RETURN NEW;
END $$;

DROP FUNCTION IF EXISTS public.create_social_reward_wallet_campaign(text,text,text,text,text,integer,boolean,uuid);
CREATE OR REPLACE FUNCTION public.create_social_reward_wallet_campaign(
 p_platform text,p_account_url text,p_account_handle text,p_campaign_title text,p_instructions text,
 p_max_completions integer,p_advertiser_authorised boolean,p_request_id uuid,
 p_action_type text DEFAULT 'follow',p_post_url text DEFAULT NULL,p_comment_instruction text DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'pg_catalog','public','private' AS $$
DECLARE
 v_actor uuid:=auth.uid(); v_budget bigint; v_balance bigint; v_campaign_id uuid; v_post_id uuid;
 v_existing public.social_reward_campaigns%rowtype;
 v_url text:=btrim(coalesce(p_account_url,'')); v_handle text:=btrim(coalesce(p_account_handle,''));
 v_title text:=btrim(coalesce(p_campaign_title,'')); v_instructions text:=btrim(coalesce(p_instructions,''));
 v_post_url text:=nullif(btrim(coalesce(p_post_url,'')),'');
 v_comment text:=nullif(btrim(coalesce(p_comment_instruction,'')),'');
 v_advertiser_rate integer; v_earner_rate integer;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Sign in before creating a campaign.' USING errcode='42501'; END IF;
 IF p_request_id IS NULL THEN RAISE EXCEPTION 'A campaign request ID is required.' USING errcode='22023'; END IF;
 IF p_advertiser_authorised IS DISTINCT FROM true THEN RAISE EXCEPTION 'Confirm that you are authorised to promote this account.' USING errcode='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.member_profiles mp WHERE mp.user_id=v_actor AND lower(coalesce(mp.membership_status,''))='active') THEN RAISE EXCEPTION 'Only active members can create campaigns.' USING errcode='42501'; END IF;
 IF p_action_type NOT IN ('follow','like','comment') THEN RAISE EXCEPTION 'Choose Follow, Like or Comment.' USING errcode='22023'; END IF;
 v_advertiser_rate:=CASE p_action_type WHEN 'follow' THEN 30 WHEN 'like' THEN 20 ELSE 50 END;
 v_earner_rate:=CASE p_action_type WHEN 'follow' THEN 15 WHEN 'like' THEN 10 ELSE 25 END;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_actor::text||':'||p_request_id::text,0));
 SELECT * INTO v_existing FROM public.social_reward_campaigns WHERE advertiser_id=v_actor AND advertiser_request_id=p_request_id;
 IF FOUND THEN
  IF v_existing.platform IS DISTINCT FROM p_platform OR v_existing.account_url IS DISTINCT FROM v_url OR v_existing.account_handle IS DISTINCT FROM v_handle
   OR v_existing.campaign_title IS DISTINCT FROM v_title OR v_existing.instructions IS DISTINCT FROM v_instructions OR v_existing.max_completions IS DISTINCT FROM p_max_completions
   OR v_existing.advertiser_authorised IS DISTINCT FROM p_advertiser_authorised OR v_existing.action_type IS DISTINCT FROM p_action_type
   OR v_existing.post_url IS DISTINCT FROM v_post_url OR v_existing.comment_instruction IS DISTINCT FROM v_comment THEN
   RAISE EXCEPTION 'This request ID was already used for different campaign details.' USING errcode='23505';
  END IF;
  SELECT id INTO v_post_id FROM public.member_posts WHERE social_reward_campaign_id=v_existing.id;
  SELECT balance_ngn INTO v_balance FROM public.social_reward_advertiser_wallets WHERE user_id=v_actor;
  RETURN jsonb_build_object('campaign_id',v_existing.id,'post_id',v_post_id,'status',v_existing.status,'funding_status',v_existing.funding_status,'debited_ngn',v_existing.campaign_budget_ngn,'wallet_balance_ngn',coalesce(v_balance,0),'replayed',true);
 END IF;
 IF p_platform NOT IN ('tiktok','instagram','facebook','youtube','whatsapp_channel') OR p_max_completions NOT BETWEEN 1 AND 100000
  OR length(v_handle) NOT BETWEEN 2 AND 80 OR length(v_title) NOT BETWEEN 5 AND 120 OR length(v_instructions) NOT BETWEEN 10 AND 2000
  OR v_url !~* '^https://' OR (p_action_type IN ('like','comment') AND (v_post_url IS NULL OR v_post_url !~* '^https://'))
  OR (p_action_type='follow' AND v_post_url IS NOT NULL)
  OR (p_action_type<>'comment' AND v_comment IS NOT NULL) OR length(coalesce(v_comment,''))>1000 THEN
  RAISE EXCEPTION 'Check campaign type, platform, profile URL, post URL, username, title, instructions and completion limit.' USING errcode='22023';
 END IF;
 IF (p_platform='tiktok' AND v_url !~* '^https://([a-z0-9-]+[.])*tiktok[.]com(/|$)')
  OR (p_platform='instagram' AND v_url !~* '^https://([a-z0-9-]+[.])*instagram[.]com(/|$)')
  OR (p_platform='facebook' AND v_url !~* '^https://([a-z0-9-]+[.])*(facebook[.]com|fb[.]com)(/|$)')
  OR (p_platform='youtube' AND v_url !~* '^https://([a-z0-9-]+[.])*(youtube[.]com|youtu[.]be)(/|$)')
  OR (p_platform='whatsapp_channel' AND v_url !~* '^https://([a-z0-9-]+[.])*whatsapp[.]com/channel(/|$)') THEN
  RAISE EXCEPTION 'The account URL must match the selected platform.' USING errcode='22023';
 END IF;
 v_budget:=p_max_completions::bigint*v_advertiser_rate;
 INSERT INTO public.social_reward_advertiser_wallets(user_id) VALUES(v_actor) ON CONFLICT(user_id) DO NOTHING;
 SELECT balance_ngn INTO v_balance FROM public.social_reward_advertiser_wallets WHERE user_id=v_actor FOR UPDATE;
 IF v_balance<v_budget THEN RAISE EXCEPTION 'Insufficient wallet balance. Campaign cost is % NGN and your available balance is % NGN.',v_budget,v_balance USING errcode='23514'; END IF;
 INSERT INTO public.social_reward_campaigns(advertiser_id,platform,action_type,account_url,account_handle,campaign_title,instructions,
  reward_per_member_ngn,campaign_budget_ngn,platform_fee_ngn,max_completions,approved_completions,status,funding_status,
  advertiser_authorised,advertiser_authorised_at,advertiser_request_id,post_url,comment_instruction)
 VALUES(v_actor,p_platform,p_action_type,v_url,v_handle,v_title,v_instructions,v_earner_rate,v_budget,
  p_max_completions::bigint*(v_advertiser_rate-v_earner_rate),p_max_completions,0,'active','funded',
  true,clock_timestamp(),p_request_id,v_post_url,v_comment) RETURNING id INTO v_campaign_id;
 INSERT INTO public.member_posts(author_id,content,media_paths,category,social_reward_campaign_id)
 VALUES(v_actor,v_title||chr(10)||v_instructions,'{}','Professional Services',v_campaign_id) RETURNING id INTO v_post_id;
 UPDATE public.social_reward_advertiser_wallets SET balance_ngn=balance_ngn-v_budget,updated_at=clock_timestamp()
 WHERE user_id=v_actor RETURNING balance_ngn INTO v_balance;
 INSERT INTO public.social_reward_wallet_ledger(advertiser_id,transaction_type,amount_ngn,balance_after_ngn,campaign_id)
 VALUES(v_actor,'campaign_debit',v_budget,v_balance,v_campaign_id);
 RETURN jsonb_build_object('campaign_id',v_campaign_id,'post_id',v_post_id,'status','active','funding_status','funded','debited_ngn',v_budget,'wallet_balance_ngn',v_balance);
END $$;
GRANT EXECUTE ON FUNCTION public.create_social_reward_wallet_campaign(text,text,text,text,text,integer,boolean,uuid,text,text,text) TO authenticated;
