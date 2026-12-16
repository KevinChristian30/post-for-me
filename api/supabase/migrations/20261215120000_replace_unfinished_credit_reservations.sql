DROP FUNCTION public.reserve_team_credit(text,text,text,text,boolean,boolean,text,boolean,text,integer);
ALTER TABLE public.team_social_credit_allocations
    DROP COLUMN trigger_run_id,
    DROP COLUMN trigger_attempt;

CREATE FUNCTION public.reserve_team_credit(
    p_team_id text, p_post_id text, p_account_id text, p_slot text, p_has_link boolean,
    p_enforce boolean DEFAULT false, p_content_type text DEFAULT 'text', p_enforce_general boolean DEFAULT false
) RETURNS jsonb LANGUAGE plpgsql SET search_path = public AS $$
DECLARE v_platform social_provider; v_project_type text; v_project_id text;
    v_usage team_social_credit_usage_periods; v_policy social_credit_policy;
    v_id bigint; v_previous team_social_credit_allocations;
    v_total bigint; v_links bigint; v_result jsonb;
    v_key text := jsonb_build_array(p_post_id, p_account_id, p_slot)::text;
BEGIN
    SELECT a.provider, CASE WHEN p.is_system THEN 'quickstart' ELSE 'white_label' END, p.id
    INTO v_platform, v_project_type, v_project_id
    FROM social_posts s JOIN projects p ON p.id = s.project_id
    JOIN social_provider_connections a ON a.id = p_account_id AND a.project_id = p.id
    WHERE s.id = p_post_id AND p.team_id = p_team_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Invalid credit allocation scope'; END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended('credits:' || p_team_id, 0));
    SELECT * INTO v_previous FROM team_social_credit_allocations WHERE operation_key = v_key;
    IF v_previous.status = 'consumed' THEN
        SELECT to_jsonb(r) - 'id' - 'created_at' - 'updated_at' INTO v_result
        FROM social_post_results r WHERE r.id = v_previous.post_result_id AND r.success;
        RETURN jsonb_build_object('status', 'consumed', 'result', coalesce(v_result,
            jsonb_build_object('success', true, 'post_id', p_post_id, 'provider_connection_id', p_account_id,
                'provider_post_id', v_previous.provider_post_id)));
    ELSIF v_previous.status = 'reserved' THEN
        -- Release before checking quota so the replacement never counts its own hold.
        UPDATE team_social_credit_allocations SET status = 'released', updated_at = now() WHERE id = v_previous.id;
    END IF;

    SELECT * INTO v_usage FROM team_social_credit_usage_periods
    WHERE team_id = p_team_id AND start_at <= now() AND end_at > now()
    ORDER BY start_at DESC LIMIT 1;
    IF NOT FOUND THEN RETURN jsonb_build_object('status', 'quota_unavailable'); END IF;
    SELECT * INTO STRICT v_policy FROM social_credit_policy WHERE code = v_usage.credit_code AND version = v_usage.credit_version;

    IF p_enforce_general AND v_policy.credits IS NOT NULL AND v_policy.upgrade_to_code IS NULL THEN
        SELECT count(*) INTO v_total FROM team_social_credit_allocations
        WHERE social_credit_usage_period_id = v_usage.id AND status = 'reserved';
        IF v_usage.credits_used + v_total >= v_policy.credits THEN
            RETURN jsonb_build_object('status', 'quota_general', 'cap', v_policy.credits, 'reset_at', v_usage.end_at);
        END IF;
    END IF;
    IF p_enforce AND v_platform = 'x' AND v_project_type = 'quickstart'
        AND (v_policy.x_credits IS NOT NULL OR v_policy.x_link_credits IS NOT NULL) THEN
        SELECT count(*), count(*) FILTER (WHERE 'with_link' = ANY(tags)) INTO v_total, v_links
        FROM team_social_credit_allocations WHERE social_credit_usage_period_id = v_usage.id
            AND platform = 'x' AND project_type = 'quickstart' AND status = 'reserved';
        IF v_usage.x_credits_used + v_total >= v_policy.x_credits THEN
            RETURN jsonb_build_object('status', 'quota_total', 'cap', v_policy.x_credits, 'reset_at', v_usage.end_at);
        END IF;
        IF p_has_link AND v_usage.x_link_credits_used + v_links >= v_policy.x_link_credits THEN
            RETURN jsonb_build_object('status', 'quota_link', 'cap', v_policy.x_link_credits, 'reset_at', v_usage.end_at);
        END IF;
    END IF;

    -- A fresh identity prevents delayed finalization from mutating the replacement.
    DELETE FROM team_social_credit_allocations WHERE id = v_previous.id AND status = 'released';
    INSERT INTO team_social_credit_allocations(social_credit_usage_period_id, operation_key, project_type, platform,
        content_type, tags, project_id, team_id, status, post_id)
    VALUES (v_usage.id, v_key, v_project_type, v_platform, p_content_type,
        CASE WHEN v_platform = 'x' AND p_has_link THEN ARRAY['with_link'] ELSE ARRAY[]::text[] END,
        v_project_id, p_team_id, 'reserved', p_post_id) RETURNING id INTO v_id;
    RETURN jsonb_build_object('status', 'admitted', 'id', v_id);
END;
$$;

REVOKE ALL ON FUNCTION public.reserve_team_credit(text,text,text,text,boolean,boolean,text,boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reserve_team_credit(text,text,text,text,boolean,boolean,text,boolean) TO service_role;
