
BEGIN;

DO $$
DECLARE
    v_household_id UUID;
    v_user1 UUID;
    v_user2 UUID;
BEGIN
    SELECT id INTO v_user1
    FROM auth.users
    WHERE email = 'user1@smartfridge.example';

    SELECT id INTO v_user2
    FROM auth.users
    WHERE email = 'user2@smartfridge.example';

    IF v_user1 IS NULL OR v_user2 IS NULL THEN
        RAISE EXCEPTION 'Chua tao du 2 tai khoan';
    END IF;

    SELECT id INTO v_household_id
    FROM public.households
    WHERE created_by = v_user1
      AND name = 'Tu lanh gia dinh'
    LIMIT 1;

    IF v_household_id IS NULL THEN
        INSERT INTO public.households (
            name, created_by
        )
        VALUES (
            'Tu lanh gia dinh', v_user1
        )
        RETURNING id INTO v_household_id;
    END IF;

    INSERT INTO public.household_members (
        household_id,
        user_id,
        display_name,
        role
    )
    VALUES
        (
            v_household_id,
            v_user1,
            'Nguoi dung 1',
            'owner'
        ),
        (
            v_household_id,
            v_user2,
            'Nguoi dung 2',
            'member'
        )
    ON CONFLICT (household_id, user_id)
    DO NOTHING;

END $$;

-- Tat chuc nang tao gia dinh va moi thanh vien

REVOKE EXECUTE ON FUNCTION
    public.create_household(TEXT, TEXT),
    public.join_household(TEXT, TEXT),
    public.rotate_invite_code(UUID)
FROM PUBLIC, anon, authenticated;

COMMIT;

SELECT 'FAMILY SETUP SUCCESS' AS status;
