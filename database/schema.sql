
BEGIN;

-- =========================================
-- SMART FRIDGE V2.0.2.1
-- PRIVATE FAMILY - MINH & MY
-- =========================================

-- 1. HOUSEHOLDS

CREATE TABLE public.households (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name TEXT NOT NULL,
    created_by UUID REFERENCES auth.users(id),
    created_at TIMESTAMPTZ DEFAULT now()
);

-- 2. HOUSEHOLD MEMBERS

CREATE TABLE public.household_members (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    household_id UUID NOT NULL
        REFERENCES public.households(id)
        ON DELETE CASCADE,
    user_id UUID NOT NULL
        REFERENCES auth.users(id)
        ON DELETE CASCADE,
    display_name TEXT NOT NULL,
    role TEXT NOT NULL DEFAULT 'member'
        CHECK (role IN ('owner', 'member')),
    joined_at TIMESTAMPTZ DEFAULT now(),
    UNIQUE (household_id, user_id)
);

-- 3. FOODS

CREATE TABLE public.foods (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    household_id UUID NOT NULL
        REFERENCES public.households(id)
        ON DELETE CASCADE,
    name TEXT NOT NULL
        CHECK (length(trim(name)) > 0),
    category TEXT NOT NULL DEFAULT 'other',
    compartment TEXT NOT NULL
        CHECK (compartment IN ('freezer', 'cooler')),
    quantity NUMERIC(12,3) NOT NULL
        CHECK (quantity >= 0),
    initial_quantity NUMERIC(12,3) NOT NULL DEFAULT 1
        CHECK (initial_quantity > 0),
    unit TEXT NOT NULL DEFAULT 'g',
    icon TEXT DEFAULT '🍱',
    purchase_date DATE DEFAULT CURRENT_DATE,
    expiry_date DATE,
    note TEXT,
    created_by UUID REFERENCES auth.users(id)
        ON DELETE SET NULL,
    updated_by UUID REFERENCES auth.users(id)
        ON DELETE SET NULL,
    created_at TIMESTAMPTZ DEFAULT now(),
    updated_at TIMESTAMPTZ DEFAULT now()
);

-- 4. FOOD HISTORY

CREATE TABLE public.food_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    household_id UUID NOT NULL
        REFERENCES public.households(id)
        ON DELETE CASCADE,
    food_id UUID REFERENCES public.foods(id)
        ON DELETE SET NULL,
    food_name TEXT NOT NULL,
    action TEXT NOT NULL
        CHECK (action IN (
            'add',
            'consume',
            'restock',
            'update',
            'delete',
            'move'
        )),
    quantity_before NUMERIC(12,3),
    quantity_after NUMERIC(12,3),
    unit TEXT,
    performed_by UUID REFERENCES auth.users(id)
        ON DELETE SET NULL,
    note TEXT,
    created_at TIMESTAMPTZ DEFAULT now()
);

-- 5. SHOPPING LIST

CREATE TABLE public.shopping_list (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    household_id UUID NOT NULL
        REFERENCES public.households(id)
        ON DELETE CASCADE,
    name TEXT NOT NULL
        CHECK (length(trim(name)) > 0),
    quantity NUMERIC(12,3) DEFAULT 1
        CHECK (quantity > 0),
    unit TEXT DEFAULT 'cái',
    is_purchased BOOLEAN NOT NULL DEFAULT false,
    created_by UUID DEFAULT auth.uid()
    REFERENCES auth.users(id)
        ON DELETE SET NULL,
    created_at TIMESTAMPTZ DEFAULT now()
);

-- =========================================
-- INDEXES
-- =========================================

CREATE INDEX idx_members_user
ON public.household_members(user_id);

CREATE INDEX idx_foods_household
ON public.foods(household_id);

CREATE INDEX idx_foods_compartment
ON public.foods(household_id, compartment);

CREATE INDEX idx_foods_expiry
ON public.foods(household_id, expiry_date);

CREATE INDEX idx_history_household
ON public.food_history(household_id, created_at DESC);

CREATE INDEX idx_shopping_household
ON public.shopping_list(household_id);

-- =========================================
-- AUTO SETUP MINH & MY
-- =========================================

DO $$
DECLARE
    v_minh UUID;
    v_my UUID;
    v_household UUID;
BEGIN

    SELECT id INTO v_minh
    FROM auth.users
    WHERE email = 'pnminh319.vt@gmail.com';

    SELECT id INTO v_my
    FROM auth.users
    WHERE email = 'mytruong2k@gmail.com';

    IF v_minh IS NULL OR v_my IS NULL THEN
        RAISE EXCEPTION
            'Khong tim thay du 2 tai khoan Minh va My';
    END IF;

    INSERT INTO public.households (
        name,
        created_by
    )
    VALUES (
        'Tủ lạnh Minh & My',
        v_minh
    )
    RETURNING id INTO v_household;

    INSERT INTO public.household_members (
        household_id,
        user_id,
        display_name,
        role
    )
    VALUES
        (v_household, v_minh, 'Minh', 'owner'),
        (v_household, v_my, 'My', 'member');

END $$;

-- =========================================
-- SECURITY FUNCTION
-- =========================================

CREATE FUNCTION public.is_household_member(
    p_household_id UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM public.household_members
        WHERE household_id = p_household_id
        AND user_id = auth.uid()
    );
$$;

-- =========================================
-- ROW LEVEL SECURITY
-- =========================================

ALTER TABLE public.households
ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.household_members
ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.foods
ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.food_history
ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.shopping_list
ENABLE ROW LEVEL SECURITY;

CREATE POLICY household_read
ON public.households
FOR SELECT TO authenticated
USING (
    public.is_household_member(id)
);

CREATE POLICY members_read
ON public.household_members
FOR SELECT TO authenticated
USING (
    public.is_household_member(household_id)
);

CREATE POLICY foods_read
ON public.foods
FOR SELECT TO authenticated
USING (
    public.is_household_member(household_id)
);

CREATE POLICY foods_insert
ON public.foods
FOR INSERT TO authenticated
WITH CHECK (
    public.is_household_member(household_id)
);

CREATE POLICY foods_update
ON public.foods
FOR UPDATE TO authenticated
USING (
    public.is_household_member(household_id)
)
WITH CHECK (
    public.is_household_member(household_id)
);

CREATE POLICY foods_delete
ON public.foods
FOR DELETE TO authenticated
USING (
    public.is_household_member(household_id)
);

CREATE POLICY history_read
ON public.food_history
FOR SELECT TO authenticated
USING (
    public.is_household_member(household_id)
);

CREATE POLICY shopping_manage
ON public.shopping_list
FOR ALL TO authenticated
USING (
    public.is_household_member(household_id)
)
WITH CHECK (
    public.is_household_member(household_id)
);

-- =========================================
-- AUTO UPDATE FOOD METADATA
-- =========================================

CREATE FUNCTION public.prepare_food()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN

    IF TG_OP = 'INSERT' THEN

        NEW.created_by := auth.uid();
        NEW.initial_quantity := NEW.quantity;
        NEW.created_at := now();

    ELSE

        IF NEW.household_id IS DISTINCT FROM
            OLD.household_id THEN
            RAISE EXCEPTION
                'Khong duoc thay doi household';
        END IF;

        NEW.id := OLD.id;
        NEW.created_by := OLD.created_by;
        NEW.created_at := OLD.created_at;
        NEW.initial_quantity := OLD.initial_quantity;

    END IF;

    NEW.updated_by := auth.uid();
    NEW.updated_at := now();

    RETURN NEW;

END;
$$;

CREATE TRIGGER trg_prepare_food
BEFORE INSERT OR UPDATE
ON public.foods
FOR EACH ROW
EXECUTE FUNCTION public.prepare_food();

-- =========================================
-- AUTO FOOD HISTORY
-- =========================================

CREATE FUNCTION public.log_food_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_action TEXT;
BEGIN

    IF TG_OP = 'INSERT' THEN

        INSERT INTO public.food_history (
            household_id,
            food_id,
            food_name,
            action,
            quantity_before,
            quantity_after,
            unit,
            performed_by
        )
        VALUES (
            NEW.household_id,
            NEW.id,
            NEW.name,
            'add',
            0,
            NEW.quantity,
            NEW.unit,
            auth.uid()
        );

        RETURN NEW;

    ELSIF TG_OP = 'UPDATE' THEN

        v_action := CASE
            WHEN NEW.quantity < OLD.quantity
                THEN 'consume'
            WHEN NEW.quantity > OLD.quantity
                THEN 'restock'
            WHEN NEW.compartment <> OLD.compartment
                THEN 'move'
            ELSE 'update'
        END;

        INSERT INTO public.food_history (
            household_id,
            food_id,
            food_name,
            action,
            quantity_before,
            quantity_after,
            unit,
            performed_by
        )
        VALUES (
            NEW.household_id,
            NEW.id,
            NEW.name,
            v_action,
            OLD.quantity,
            NEW.quantity,
            NEW.unit,
            auth.uid()
        );

        RETURN NEW;

    ELSIF TG_OP = 'DELETE' THEN

        IF EXISTS (
            SELECT 1
            FROM public.households
            WHERE id = OLD.household_id
        ) THEN

            INSERT INTO public.food_history (
                household_id,
                food_name,
                action,
                quantity_before,
                quantity_after,
                unit,
                performed_by
            )
            VALUES (
                OLD.household_id,
                OLD.name,
                'delete',
                OLD.quantity,
                0,
                OLD.unit,
                auth.uid()
            );

        END IF;

        RETURN OLD;

    END IF;

    RETURN NULL;

END;
$$;

CREATE TRIGGER trg_food_history
AFTER INSERT OR UPDATE OR DELETE
ON public.foods
FOR EACH ROW
EXECUTE FUNCTION public.log_food_change();

-- =========================================
-- CONSUME FOOD
-- =========================================

CREATE FUNCTION public.consume_food(
    p_food_id UUID,
    p_quantity NUMERIC
)
RETURNS NUMERIC
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_food public.foods%ROWTYPE;
    v_remaining NUMERIC;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Chua dang nhap';
    END IF;

    IF p_quantity IS NULL
       OR p_quantity <= 0
       OR p_quantity > 999999999.999
       OR p_quantity <> round(p_quantity, 3) THEN
        RAISE EXCEPTION 'So luong khong hop le';
    END IF;

    SELECT *
    INTO v_food
    FROM public.foods
    WHERE id = p_food_id
    AND public.is_household_member(household_id)
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Khong tim thay thuc pham';
    END IF;

    IF p_quantity > v_food.quantity THEN
        RAISE EXCEPTION 'Khong du so luong';
    END IF;

    UPDATE public.foods
    SET quantity = quantity - p_quantity
    WHERE id = p_food_id
    RETURNING quantity INTO v_remaining;

    RETURN v_remaining;

END;
$$;

-- =========================================
-- RESTOCK FOOD
-- =========================================

CREATE FUNCTION public.restock_food(
    p_food_id UUID,
    p_quantity NUMERIC
)
RETURNS NUMERIC
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_remaining NUMERIC;
BEGIN

    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Chua dang nhap';
    END IF;

    IF p_quantity IS NULL
       OR p_quantity <= 0
       OR p_quantity > 999999999.999
       OR p_quantity <> round(p_quantity, 3) THEN
        RAISE EXCEPTION 'So luong khong hop le';
    END IF;

    UPDATE public.foods
    SET quantity = quantity + p_quantity
    WHERE id = p_food_id
    AND public.is_household_member(household_id)
    RETURNING quantity INTO v_remaining;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Khong tim thay thuc pham';
    END IF;

    RETURN v_remaining;

END;
$$;

-- =========================================
-- API PERMISSIONS
-- =========================================

REVOKE ALL ON
    public.households,
    public.household_members,
    public.foods,
    public.food_history,
    public.shopping_list
FROM PUBLIC, anon, authenticated;

GRANT SELECT ON
    public.households,
    public.household_members,
    public.food_history
TO authenticated;

GRANT SELECT, INSERT, DELETE
ON public.foods
TO authenticated;

GRANT UPDATE (
    name,
    category,
    compartment,
    icon,
    purchase_date,
    expiry_date,
    note
)
ON public.foods
TO authenticated;

GRANT SELECT, DELETE
ON public.shopping_list
TO authenticated;

GRANT INSERT (
    household_id,
    name,
    quantity,
    unit,
    is_purchased
)
ON public.shopping_list
TO authenticated;

GRANT UPDATE (
    name,
    quantity,
    unit,
    is_purchased
)
ON public.shopping_list
TO authenticated;

REVOKE ALL ON FUNCTION
    public.is_household_member(UUID),
    public.consume_food(UUID, NUMERIC),
    public.restock_food(UUID, NUMERIC),
    public.prepare_food(),
    public.log_food_change()
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
    public.is_household_member(UUID),
    public.consume_food(UUID, NUMERIC),
    public.restock_food(UUID, NUMERIC)
TO authenticated;

-- =========================================
-- REALTIME SYNC
-- =========================================

ALTER PUBLICATION supabase_realtime
ADD TABLE public.foods;

ALTER PUBLICATION supabase_realtime
ADD TABLE public.food_history;

ALTER PUBLICATION supabase_realtime
ADD TABLE public.shopping_list;

COMMIT;

-- =========================================
-- SETUP RESULT
-- =========================================

SELECT
    'SMART FRIDGE SETUP SUCCESS' AS status,
    (
        SELECT count(*)
        FROM public.households
    ) AS households,
    (
        SELECT count(*)
        FROM public.household_members
    ) AS members;
