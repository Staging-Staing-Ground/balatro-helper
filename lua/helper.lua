-- Balatro Helper (integrated UI build)
--
-- This Lua chunk is embedded into version.dll at build time from this exact
-- source file. The injector inserts it immediately after G:start_up() in
-- Balatro's main.lua. It does not load external Lua, access the network, or
-- write files. Score calculation only reads game state and does not call
-- Joker calculate functions or consume RNG. The two helper buttons only
-- change card highlighting when the player clicks them.
--
-- F8: show/hide helper UI
-- F9: show/hide exact next draws (cheat mode, off by default)

local config = {
    enabled = true,
    show_next_draws = false,
    show_shop_tips = true,
}

local BH = {
    visible = true,
    lines = {},
    signature = nil,
    last_update = 0,
    ui = nil,
    ui_signature = nil,
    best_cards = {},
    sufficient_cards = {},
    suggested_discard = {},
}

local function is_table(v) return type(v) == "table" end
local function num(v, fallback)
    v = tonumber(v)
    if v == nil then return fallback or 0 end
    return v
end
local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end
local function round(v) return math.floor(v + 0.5) end

local function fmt(v)
    v = num(v, 0)
    local sign = v < 0 and "-" or ""
    v = math.abs(v)
    if v >= 1e12 then return sign .. string.format("%.3g", v) end
    local s
    if v == math.floor(v) then s = string.format("%d", v)
    else s = string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", "") end
    local int, frac = s:match("^(%d+)(.*)$")
    if int then
        local out = ""
        while #int > 3 do
            out = "," .. int:sub(-3) .. out
            int = int:sub(1, -4)
        end
        s = int .. out .. (frac or "")
    end
    return sign .. s
end

local function center_key(card)
    if not is_table(card) then return "" end
    if is_table(card.config) and is_table(card.config.center) and card.config.center.key then
        return tostring(card.config.center.key)
    end
    if is_table(card.ability) and card.ability.key then return tostring(card.ability.key) end
    return ""
end

local function card_name(card)
    if not is_table(card) then return "?" end
    if is_table(card.ability) and card.ability.name then return tostring(card.ability.name) end
    if is_table(card.config) and is_table(card.config.center) and card.config.center.name then
        return tostring(card.config.center.name)
    end
    local key = center_key(card)
    return key ~= "" and key or "Card"
end

local function area_cards(area)
    if is_table(area) and is_table(area.cards) then return area.cards end
    return {}
end

local function jokers() return area_cards(G and G.jokers) end
local function hand_cards() return area_cards(G and G.hand) end

local function has_joker(key, include_debuffed)
    for _, j in ipairs(jokers()) do
        if center_key(j) == key and (include_debuffed or not j.debuff) then return true end
    end
    return false
end

local function count_joker(key)
    local n = 0
    for _, j in ipairs(jokers()) do
        if center_key(j) == key and not j.debuff then n = n + 1 end
    end
    return n
end

local RANK_LABEL = {
    [2]="2", [3]="3", [4]="4", [5]="5", [6]="6", [7]="7", [8]="8",
    [9]="9", [10]="10", [11]="J", [12]="Q", [13]="K", [14]="A",
}
local SUIT_LABEL = { Spades="S", Hearts="H", Clubs="C", Diamonds="D" }

local function rank(card)
    if is_table(card) and is_table(card.base) then return num(card.base.id, 0) end
    return 0
end
local function suit(card)
    if is_table(card) and is_table(card.base) then return card.base.suit end
    return nil
end
local function enhancement(card)
    local key = center_key(card)
    if key:sub(1, 2) == "m_" then return key end
    return nil
end
local function is_stone(card) return enhancement(card) == "m_stone" end

local function card_label(card)
    if is_stone(card) then return "Stone" end
    local r = RANK_LABEL[rank(card)] or "?"
    local s = SUIT_LABEL[suit(card)] or "?"
    local label = r .. s
    local enh = enhancement(card)
    if enh == "m_bonus" then label = label .. "+"
    elseif enh == "m_mult" then label = label .. "M"
    elseif enh == "m_wild" then label = label .. "W"
    elseif enh == "m_glass" then label = label .. "G"
    elseif enh == "m_steel" then label = label .. "St"
    elseif enh == "m_gold" then label = label .. "$"
    elseif enh == "m_lucky" then label = label .. "L" end
    if card and card.seal then label = label .. "/" .. tostring(card.seal):sub(1, 1) end
    if card and card.debuff then label = label .. "!" end
    return label
end

local function cards_label(cards)
    local out = {}
    for _, c in ipairs(cards or {}) do out[#out + 1] = card_label(c) end
    return table.concat(out, " ")
end

local function is_face(card)
    if is_stone(card) then return false end
    if has_joker("j_pareidolia") then return true end
    local r = rank(card)
    return r >= 11 and r <= 13
end

local function is_suit(card, wanted)
    if not card or card.debuff or is_stone(card) then return false end
    if enhancement(card) == "m_wild" then return true end
    local s = suit(card)
    if s == wanted then return true end
    if has_joker("j_smeared") then
        if (s == "Hearts" or s == "Diamonds") and (wanted == "Hearts" or wanted == "Diamonds") then return true end
        if (s == "Spades" or s == "Clubs") and (wanted == "Spades" or wanted == "Clubs") then return true end
    end
    return false
end

local function probability_multiplier()
    local p = 1
    if G and is_table(G.GAME) and is_table(G.GAME.probabilities) then
        p = num(G.GAME.probabilities.normal, 1)
    end
    if has_joker("j_oops") then p = p * 2 end
    return p
end

local function full_deck()
    if G and is_table(G.playing_cards) and #G.playing_cards > 0 then return G.playing_cards end
    local out, seen = {}, {}
    for _, area in ipairs({ G and G.deck, G and G.hand, G and G.discard }) do
        for _, c in ipairs(area_cards(area)) do
            if not seen[c] then seen[c] = true; out[#out + 1] = c end
        end
    end
    return out
end

local function current_round()
    if G and is_table(G.GAME) and is_table(G.GAME.current_round) then return G.GAME.current_round end
    return {}
end

local function ability_extra(card)
    if is_table(card) and is_table(card.ability) and is_table(card.ability.extra) then
        return card.ability.extra
    end
    return {}
end

local function extra_num(card, key, fallback)
    local extra = ability_extra(card)
    if extra[key] ~= nil then return num(extra[key], fallback) end
    if is_table(card) and is_table(card.ability) and card.ability[key] ~= nil then
        return num(card.ability[key], fallback)
    end
    return fallback or 0
end

-- ---------------------------------------------------------------------------
-- Score estimation
-- ---------------------------------------------------------------------------

local SUIT_JOKERS = {
    j_greedy_joker = "Diamonds", j_lusty_joker = "Hearts",
    j_wrathful_joker = "Spades", j_gluttonous_joker = "Clubs",
}

local function apply_edition(state, card)
    if not card or card.debuff or not is_table(card.edition) then return end
    if card.edition.foil then state.chips = state.chips + 50
    elseif card.edition.holo then state.mult = state.mult + 10
    elseif card.edition.polychrome then state.mult = state.mult * 1.5 end
end

local function apply_scored_card(state, card)
    if not card or card.debuff then return end
    local enh = enhancement(card)
    if enh == "m_stone" then
        state.chips = state.chips + 50
    else
        state.chips = state.chips + num(card.base and card.base.nominal, 0)
    end
    if is_table(card.ability) then
        state.chips = state.chips + num(card.ability.perma_bonus, 0)
    end
    if enh == "m_bonus" then state.chips = state.chips + 30
    elseif enh == "m_mult" then state.mult = state.mult + 4
    elseif enh == "m_glass" then
        state.mult = state.mult * 2
        state.notes["Glass may break"] = true
    elseif enh == "m_lucky" then
        local p = probability_multiplier()
        state.mult = state.mult + 20 * math.min(1, p / 5)
        state.dollars = state.dollars + 20 * math.min(1, p / 15)
        state.notes["Lucky = expected value"] = true
    end
    apply_edition(state, card)
    if card.seal == "Gold" then state.dollars = state.dollars + 3 end
end

local function apply_on_scored_jokers(state, card)
    if not card or card.debuff then return end
    local r = rank(card)
    for _, j in ipairs(jokers()) do
        if not j.debuff then
            local key = center_key(j)
            local wanted_suit = SUIT_JOKERS[key]
            if wanted_suit and is_suit(card, wanted_suit) then
                state.mult = state.mult + extra_num(j, "s_mult", 3)
            elseif key == "j_fibonacci" and (r == 14 or r == 2 or r == 3 or r == 5 or r == 8) then
                state.mult = state.mult + 8
            elseif key == "j_scary_face" and is_face(card) then
                state.chips = state.chips + 30
            elseif key == "j_even_steven" and r % 2 == 0 and r <= 10 then
                state.mult = state.mult + 4
            elseif key == "j_odd_todd" and (r % 2 == 1 or r == 14) then
                state.chips = state.chips + 31
            elseif key == "j_scholar" and r == 14 then
                state.chips = state.chips + 20; state.mult = state.mult + 4
            elseif key == "j_walkie_talkie" and (r == 10 or r == 4) then
                state.chips = state.chips + 10; state.mult = state.mult + 4
            elseif key == "j_smiley" and is_face(card) then
                state.mult = state.mult + 5
            elseif key == "j_arrowhead" and is_suit(card, "Spades") then
                state.chips = state.chips + 50
            elseif key == "j_onyx_agate" and is_suit(card, "Clubs") then
                state.mult = state.mult + 7
            elseif key == "j_rough_gem" and is_suit(card, "Diamonds") then
                state.dollars = state.dollars + 1
            elseif key == "j_bloodstone" and is_suit(card, "Hearts") then
                local p = math.min(1, probability_multiplier() / 3)
                state.mult = state.mult * (1 + p)
                state.notes["Bloodstone = expected value"] = true
            elseif key == "j_photograph" and is_face(card) and not state.photo_used then
                state.mult = state.mult * 2; state.photo_used = true
            elseif key == "j_ancient" then
                local ancient = current_round().ancient_card
                if is_table(ancient) and ancient.suit and is_suit(card, ancient.suit) then
                    state.mult = state.mult * 1.5
                end
            elseif key == "j_idol" then
                local idol = current_round().idol_card
                if is_table(idol) and idol.rank == r and idol.suit and is_suit(card, idol.suit) then
                    state.mult = state.mult * 2
                end
            elseif key == "j_triboulet" and (r == 12 or r == 13) then
                state.mult = state.mult * 2
            elseif key == "j_business" and is_face(card) then
                state.dollars = state.dollars + 2 * math.min(1, probability_multiplier() / 2)
                state.notes["Chance money = expected"] = true
            elseif key == "j_golden_ticket" and enhancement(card) == "m_gold" then
                state.dollars = state.dollars + 4
            elseif key == "j_hiker" then
                state.notes["Hiker improves future hands"] = true
            elseif key == "j_wee" and r == 2 then
                state.notes["Wee Joker scales on 2s"] = true
            end
        end
    end
end

local function repetitions_for(state, card, index)
    local reps = 1
    if card and not card.debuff and card.seal == "Red" then reps = reps + 1 end
    local r = rank(card)
    for _, j in ipairs(jokers()) do
        if not j.debuff then
            local key = center_key(j)
            if key == "j_hack" and r >= 2 and r <= 5 then reps = reps + 1
            elseif key == "j_sock_and_buskin" and is_face(card) then reps = reps + 1
            elseif key == "j_hanging_chad" and index == 1 then reps = reps + 2
            elseif key == "j_dusk" and num(current_round().hands_left, 99) <= 1 then reps = reps + 1
            elseif key == "j_selzer" then reps = reps + 1 end
        end
    end
    return reps
end

local function apply_held_effects(state, played_set)
    local mime = count_joker("j_mime")
    for _, card in ipairs(hand_cards()) do
        if not played_set[card] and not card.debuff then
            local reps = 1 + mime
            if card.seal == "Red" then reps = reps + 1 end
            for _ = 1, reps do
                if enhancement(card) == "m_steel" then state.mult = state.mult * 1.5 end
                if rank(card) == 13 then
                    for _ = 1, count_joker("j_baron") do state.mult = state.mult * 1.5 end
                end
                if rank(card) == 12 then
                    state.mult = state.mult + 13 * count_joker("j_shoot_the_moon")
                end
                if is_face(card) then
                    state.dollars = state.dollars
                        + 2 * math.min(1, probability_multiplier() / 2) * count_joker("j_reserved_parking")
                end
            end
        end
    end
end

local apply_main_joker
apply_main_joker = function(state, joker, index, depth)
    if not joker or joker.debuff or depth > 4 then return end
    local key = center_key(joker)
    local ability = is_table(joker.ability) and joker.ability or {}
    local extra = ability_extra(joker)
    local cr = current_round()
    local dollars = num(G and G.GAME and G.GAME.dollars, 0)
    local handled = true

    if key == "j_blueprint" then
        local target = jokers()[index + 1]
        if target and center_key(target) ~= "j_blueprint" then
            apply_main_joker(state, target, index + 1, depth + 1)
            state.notes["Copy Joker approximated"] = true
        end
    elseif key == "j_brainstorm" then
        local target = jokers()[1]
        if target and target ~= joker then
            apply_main_joker(state, target, 1, depth + 1)
            state.notes["Copy Joker approximated"] = true
        end
    elseif key == "j_joker" then state.mult = state.mult + 4
    elseif key == "j_half" then
        if #state.cards <= 3 then state.mult = state.mult + 20 end
    elseif key == "j_banner" then
        state.chips = state.chips + 30 * num(cr.discards_left, 0)
    elseif key == "j_mystic_summit" then
        if num(cr.discards_left, 1) == 0 then state.mult = state.mult + 15 end
    elseif key == "j_misprint" then
        state.mult = state.mult + 11.5
        state.notes["Misprint = average +11.5"] = true
    elseif key == "j_abstract" then state.mult = state.mult + 3 * #jokers()
    elseif key == "j_supernova" then
        local hand = G and G.GAME and is_table(G.GAME.hands) and G.GAME.hands[state.hand_name]
        state.mult = state.mult + num(hand and hand.played, 0)
    elseif key == "j_blackboard" then
        local all_black, any_held = true, false
        for _, c in ipairs(hand_cards()) do
            if not state.played_set[c] then
                any_held = true
                if not (is_suit(c, "Spades") or is_suit(c, "Clubs")) then all_black = false end
            end
        end
        if any_held and all_black then state.mult = state.mult * 3 end
    elseif key == "j_blue_joker" then
        state.chips = state.chips + 2 * #area_cards(G and G.deck)
    elseif key == "j_stone" then
        local n = 0
        for _, c in ipairs(full_deck()) do if is_stone(c) then n = n + 1 end end
        state.chips = state.chips + 25 * n
    elseif key == "j_bull" then state.chips = state.chips + 2 * math.max(0, dollars)
    elseif key == "j_bootstraps" then
        state.mult = state.mult + 2 * math.floor(math.max(0, dollars) / 5)
    elseif key == "j_erosion" then
        local starting = num(G and G.GAME and G.GAME.starting_deck_size, 52)
        state.mult = state.mult + 4 * math.max(0, starting - #full_deck())
    elseif key == "j_swashbuckler" then
        local total = 0
        for _, other in ipairs(jokers()) do
            if other ~= joker then total = total + num(other.sell_cost, 0) end
        end
        state.mult = state.mult + total
    elseif key == "j_baseball" then
        for _, other in ipairs(jokers()) do
            local rarity = other.config and other.config.center and other.config.center.rarity
            if rarity == 2 then state.mult = state.mult * 1.5 end
        end
    elseif key == "j_flower_pot" then
        local suits = {}
        for _, c in ipairs(state.scoring) do
            for _, s in ipairs({ "Spades", "Hearts", "Clubs", "Diamonds" }) do
                if is_suit(c, s) then suits[s] = true end
            end
        end
        if suits.Spades and suits.Hearts and suits.Clubs and suits.Diamonds then
            state.mult = state.mult * 3
        end
    elseif key == "j_seeing_double" then
        local club, other = false, false
        for _, c in ipairs(state.scoring) do
            if is_suit(c, "Clubs") then club = true
            elseif not is_stone(c) then other = true end
        end
        if club and other then state.mult = state.mult * 2 end
    elseif key == "j_duo" or key == "j_trio" or key == "j_family"
        or key == "j_order" or key == "j_tribe" then
        local need = { j_duo="Pair", j_trio="Three of a Kind", j_family="Four of a Kind",
                       j_order="Straight", j_tribe="Flush" }
        local x = { j_duo=2, j_trio=3, j_family=4, j_order=3, j_tribe=2 }
        if is_table(state.poker_hands) and state.poker_hands[need[key]]
            and #state.poker_hands[need[key]] > 0 then
            state.mult = state.mult * x[key]
        end
    elseif key == "j_card_sharp" then
        local hand = G and G.GAME and is_table(G.GAME.hands) and G.GAME.hands[state.hand_name]
        if hand and num(hand.played_this_round, 0) > 0 then state.mult = state.mult * 3 end
    elseif key == "j_acrobat" then
        if num(cr.hands_left, 99) <= 1 then state.mult = state.mult * 3 end
    elseif key == "j_cavendish" then
        state.mult = state.mult * 3
        state.notes["Cavendish may go extinct"] = true
    elseif key == "j_stuntman" then state.chips = state.chips + 250
    elseif key == "j_drivers_license" then
        local enhanced = 0
        for _, c in ipairs(full_deck()) do if enhancement(c) then enhanced = enhanced + 1 end end
        if enhanced >= 16 then state.mult = state.mult * 3 end
    elseif key == "j_vampire" then
        local x = num(ability.x_mult, 1)
        for _, c in ipairs(state.scoring) do
            if enhancement(c) then x = x + 0.1 end
        end
        state.mult = state.mult * x
    elseif key == "j_obelisk" then
        local most, most_played = nil, -1
        if G and is_table(G.GAME) and is_table(G.GAME.hands) then
            for name, hand in pairs(G.GAME.hands) do
                if num(hand.played, 0) > most_played then most, most_played = name, num(hand.played, 0) end
            end
        end
        if state.hand_name ~= most then state.mult = state.mult * num(ability.x_mult, 1) end
    elseif key == "j_runner" or key == "j_square" or key == "j_castle" or key == "j_wee" then
        state.chips = state.chips + num(extra.chips, num(ability.chips, 0))
    elseif key == "j_ice_cream" then
        state.chips = state.chips + num(extra.chips, 100)
    elseif key == "j_ride_the_bus" or key == "j_green_joker" or key == "j_red_card"
        or key == "j_flash" or key == "j_popcorn" or key == "j_trousers"
        or key == "j_fortune_teller" or key == "j_gros_michel" then
        state.mult = state.mult + num(ability.mult, num(extra.mult, 0))
        if key == "j_gros_michel" then state.notes["Gros Michel may go extinct"] = true end
    elseif key == "j_constellation" or key == "j_hologram" or key == "j_madness"
        or key == "j_lucky_cat" or key == "j_campfire" or key == "j_throwback"
        or key == "j_glass" or key == "j_hit_the_road" or key == "j_caino"
        or key == "j_yorick" or key == "j_steel_joker" or key == "j_ramen"
        or key == "j_stencil" then
        state.mult = state.mult * math.max(1, num(ability.x_mult, num(extra.x_mult, 1)))
    else
        handled = false
    end

    if not handled then
        -- Generic fields cover the hand-type and flat vanilla Jokers, plus
        -- many simple modded Jokers. Conditional effects we do not know are
        -- flagged rather than silently treated as exact.
        local applied = false
        if num(ability.t_mult, 0) ~= 0 and ability.type then
            if state.hand_name == ability.type
                or (is_table(state.poker_hands) and state.poker_hands[ability.type]
                    and #state.poker_hands[ability.type] > 0) then
                state.mult = state.mult + num(ability.t_mult, 0); applied = true
            end
        end
        if num(ability.t_chips, 0) ~= 0 and ability.type then
            if state.hand_name == ability.type
                or (is_table(state.poker_hands) and state.poker_hands[ability.type]
                    and #state.poker_hands[ability.type] > 0) then
                state.chips = state.chips + num(ability.t_chips, 0); applied = true
            end
        end
        if num(ability.mult, 0) ~= 0 and not SUIT_JOKERS[key] then
            state.mult = state.mult + num(ability.mult, 0); applied = true
        end
        if num(ability.x_mult, 1) > 1 then
            state.mult = state.mult * num(ability.x_mult, 1); applied = true
        end
        if not applied and key:sub(1, 2) == "j_" then
            local passive = {
                j_four_fingers=true, j_shortcut=true, j_splash=true, j_pareidolia=true,
                j_smeared=true, j_credit_card=true, j_delayed_grat=true, j_egg=true,
                j_burglar=true, j_dna=true, j_sixth_sense=true, j_seance=true,
                j_riff_raff=true, j_vagabond=true, j_cloud_9=true, j_rocket=true,
                j_midas_mask=true, j_luchador=true, j_gift=true, j_turtle_bean=true,
                j_mail=true, j_to_the_moon=true, j_hallucination=true, j_juggler=true,
                j_drunkard=true, j_golden=true, j_diet_cola=true, j_trading=true,
                j_mr_bones=true, j_certificate=true, j_invisible=true, j_satellite=true,
                j_cartomancer=true, j_astronomer=true, j_burnt=true, j_chicot=true,
                j_perkeo=true, j_showman=true, j_chaos=true, j_fibonacci=true,
                j_scary_face=true, j_even_steven=true, j_odd_todd=true, j_scholar=true,
                j_walkie_talkie=true, j_smiley=true, j_arrowhead=true, j_onyx_agate=true,
                j_rough_gem=true, j_bloodstone=true, j_photograph=true, j_ancient=true,
                j_idol=true, j_triboulet=true, j_business=true, j_golden_ticket=true,
                j_hack=true, j_sock_and_buskin=true, j_hanging_chad=true, j_dusk=true,
                j_selzer=true, j_mime=true, j_baron=true, j_shoot_the_moon=true,
                j_reserved_parking=true, j_space=true, j_to_do_list=true,
                j_matador=true, j_oops=true, j_hiker=true,
            }
            if not passive[key] and not SUIT_JOKERS[key] then
                state.notes["Some Joker effects approximated"] = true
            end
        end
    end

    apply_edition(state, joker)
end

local function estimate(cards)
    if not cards or #cards == 0 or not G or not is_table(G.FUNCS)
        or type(G.FUNCS.get_poker_hand_info) ~= "function" then return nil end
    local ok, hand_name, _, poker_hands, scoring = pcall(G.FUNCS.get_poker_hand_info, cards)
    if not ok or not hand_name then return nil end
    scoring = scoring or {}
    if has_joker("j_splash") then scoring = cards end

    local hand = is_table(G.GAME) and is_table(G.GAME.hands) and G.GAME.hands[hand_name] or {}
    local state = {
        cards = cards, scoring = scoring, poker_hands = poker_hands,
        hand_name = hand_name, level = num(hand.level, 1),
        chips = num(hand.chips, 0), mult = num(hand.mult, 1),
        dollars = 0, notes = {}, played_set = {}, photo_used = false,
    }
    for _, c in ipairs(cards) do state.played_set[c] = true end

    local blind = is_table(G.GAME) and G.GAME.blind or nil
    if is_table(blind) and type(blind.debuff_hand) == "function" then
        local debuff_ok, debuffed = pcall(blind.debuff_hand, blind, cards, poker_hands, hand_name, true)
        if debuff_ok and debuffed then
            state.score, state.debuffed = 0, true
            return state
        end
    end
    if is_table(blind) and type(blind.modify_hand) == "function" then
        local modify_ok, mult, chips = pcall(blind.modify_hand, blind, cards, poker_hands,
            hand_name, state.mult, state.chips)
        if modify_ok and tonumber(mult) and tonumber(chips) then
            state.mult, state.chips = tonumber(mult), tonumber(chips)
        end
    end

    for i, card in ipairs(scoring) do
        local reps = repetitions_for(state, card, i)
        for _ = 1, reps do
            apply_scored_card(state, card)
            apply_on_scored_jokers(state, card)
        end
    end
    apply_held_effects(state, state.played_set)
    for i, joker in ipairs(jokers()) do apply_main_joker(state, joker, i, 0) end

    local back_key = G.GAME and G.GAME.selected_back_key
    if back_key == "b_plasma" then
        local balanced = (state.chips + state.mult) / 2
        state.chips, state.mult = balanced, balanced
        state.notes["Plasma balance applied"] = true
    end
    state.score = math.floor(state.chips * state.mult)
    return state
end

local function estimate_line(label, est)
    if not est then return label .. ": -" end
    if est.debuffed then return label .. ": " .. est.hand_name .. " is debuffed (0)" end
    return string.format("%s: %s Lv%s  %s x %s = ~%s",
        label, est.hand_name, fmt(est.level), fmt(round(est.chips)),
        fmt(math.floor(est.mult * 10) / 10), fmt(est.score))
end

local function best_play()
    local cards = hand_cards()
    local best, sufficient = nil, nil
    local blind = G and is_table(G.GAME) and G.GAME.blind or nil
    local remaining = blind and math.max(0, num(blind.chips, 0) - num(G.GAME.chips, 0)) or nil
    local n = #cards
    local max_size = math.min(5, n)
    -- Enumerate every legal 1-5 card play. Hand sizes are normally 8;
    -- the cap keeps very large modded hands from causing a frame hitch.
    if n > 14 then n = 14 end
    for mask = 1, (2 ^ n) - 1 do
        local subset, bits = {}, 0
        for i = 1, n do
            if math.floor(mask / (2 ^ (i - 1))) % 2 == 1 then
                bits = bits + 1
                subset[#subset + 1] = cards[i]
            end
        end
        if bits <= max_size then
            local est = estimate(subset)
            if est and not est.debuffed then
                if not best or est.score > best.score then best = est end
                if remaining and est.score >= remaining then
                    if not sufficient or est.score < sufficient.score
                        or (est.score == sufficient.score and #est.cards < #sufficient.cards) then
                        sufficient = est
                    end
                end
            end
        end
    end
    return best, sufficient, remaining
end

-- ---------------------------------------------------------------------------
-- Deckbuilding and shop advice
-- ---------------------------------------------------------------------------

local XMULT_JOKERS = {
    j_stencil=true, j_steel_joker=true, j_constellation=true, j_hologram=true,
    j_madness=true, j_vampire=true, j_obelisk=true, j_lucky_cat=true,
    j_baseball=true, j_campfire=true, j_throwback=true, j_glass=true,
    j_hit_the_road=true, j_caino=true, j_triboulet=true, j_yorick=true,
    j_duo=true, j_trio=true, j_family=true, j_order=true, j_tribe=true,
    j_card_sharp=true, j_acrobat=true, j_cavendish=true, j_blackboard=true,
    j_flower_pot=true, j_seeing_double=true, j_drivers_license=true,
    j_blueprint=true, j_brainstorm=true, j_photograph=true, j_ancient=true,
    j_idol=true, j_baron=true, j_bloodstone=true, j_ramen=true,
}

local RETRIGGER_JOKERS = {
    j_mime=true, j_sock_and_buskin=true, j_hanging_chad=true, j_dusk=true,
    j_selzer=true, j_hack=true,
}
local SCALING_JOKERS = {
    j_constellation=true, j_hologram=true, j_vampire=true, j_lucky_cat=true,
    j_campfire=true, j_throwback=true, j_glass=true, j_hit_the_road=true,
    j_caino=true, j_yorick=true, j_square=true, j_runner=true, j_castle=true,
    j_wee=true, j_green_joker=true, j_red_card=true, j_flash=true,
    j_trousers=true, j_ride_the_bus=true, j_fortune_teller=true, j_hiker=true,
}
local ECONOMY_JOKERS = {
    j_golden=true, j_rocket=true, j_egg=true, j_to_the_moon=true,
    j_cloud_9=true, j_delayed_grat=true, j_rough_gem=true, j_satellite=true,
}

local function build_profile()
    local profile = { suits = {}, faces = 0, enhanced = 0, steel = 0, glass = 0,
                      kings = 0, aces = 0, low = 0, deck_size = 0,
                      has_xmult = false, xmult_count = 0, retrigger_count = 0,
                      scaling_count = 0, economy_count = 0, joker_keys = {},
                      hand_name = nil, hand_level = 0, hand_played = 0, hand_levels = {} }
    for _, c in ipairs(full_deck()) do
        profile.deck_size = profile.deck_size + 1
        local s = suit(c)
        if s and not is_stone(c) then profile.suits[s] = (profile.suits[s] or 0) + 1 end
        if is_face(c) then profile.faces = profile.faces + 1 end
        if rank(c) == 13 then profile.kings = profile.kings + 1 end
        if rank(c) == 14 then profile.aces = profile.aces + 1 end
        if rank(c) and rank(c) <= 5 then profile.low = profile.low + 1 end
        if enhancement(c) then profile.enhanced = profile.enhanced + 1 end
        if enhancement(c) == "m_steel" then profile.steel = profile.steel + 1 end
        if enhancement(c) == "m_glass" then profile.glass = profile.glass + 1 end
    end
    for _, j in ipairs(jokers()) do
        local key = center_key(j)
        if key and not j.debuff then
            profile.joker_keys[key] = (profile.joker_keys[key] or 0) + 1
            if XMULT_JOKERS[key] then
                profile.has_xmult = true
                profile.xmult_count = profile.xmult_count + 1
            end
            if RETRIGGER_JOKERS[key] then profile.retrigger_count = profile.retrigger_count + 1 end
            if SCALING_JOKERS[key] then profile.scaling_count = profile.scaling_count + 1 end
            if ECONOMY_JOKERS[key] then profile.economy_count = profile.economy_count + 1 end
        end
    end
    if G and is_table(G.GAME) and is_table(G.GAME.hands) then
        local best_score = -1
        for name, hand in pairs(G.GAME.hands) do
            profile.hand_levels[name] = num(hand.level, 1)
            local score = num(hand.level, 1) * 3 + num(hand.played, 0)
            if score > best_score then
                best_score = score
                profile.hand_name, profile.hand_level, profile.hand_played =
                    name, num(hand.level, 1), num(hand.played, 0)
            end
        end
    end
    local top_suit, top_count = nil, 0
    for s, count in pairs(profile.suits) do
        if count > top_count then top_suit, top_count = s, count end
    end
    profile.top_suit, profile.top_suit_count = top_suit, top_count
    return profile
end

local function build_tip(profile)
    local ante = G and is_table(G.GAME) and is_table(G.GAME.round_resets)
        and num(G.GAME.round_resets.ante, 1) or 1
    local dollars = num(G and G.GAME and G.GAME.dollars, 0)
    if ante >= 3 and not profile.has_xmult then
        return "Build gap: no XMult yet. Prioritise XMult over more +Mult."
    end
    if dollars < 25 and ante <= 4 then
        return "Economy: build toward $25 for full interest when safe."
    end
    if profile.top_suit_count >= 18 then
        return "Deck lean: " .. profile.top_suit .. " (" .. profile.top_suit_count
            .. "). Flush/suit support is live."
    end
    if profile.faces >= 16 then
        return "Deck lean: face-heavy (" .. profile.faces .. "). Face Jokers gain value."
    end
    if profile.hand_name and profile.hand_level >= 3 then
        return "Hand focus: " .. profile.hand_name .. " Lv" .. fmt(profile.hand_level)
            .. ". Feed it Planets and matching Jokers."
    end
    if profile.steel >= 2 then
        return "Steel cards found: keep them held; Red Seals/Mime scale hard."
    end
    return "Build: secure Chips + Mult first, then XMult and retriggers."
end

-- ---------------------------------------------------------------------------
-- Prior knowledge: build archetypes, sampled forecast, Boss stress tests
--
-- Priors are readable tables/formulas, not runtime guessing. Early Antes lean
-- on archetype match; later Antes lean on sampled score distribution versus
-- known Blind growth. Sampling uses a local RNG only and never touches the
-- game's RNG or Joker calculate functions.
-- ---------------------------------------------------------------------------

local function profile_has(profile, key)
    return profile and profile.joker_keys and (profile.joker_keys[key] or 0) > 0
end

local function profile_any(profile, keys)
    for _, key in ipairs(keys) do
        if profile_has(profile, key) then return true end
    end
    return false
end

local function archetype_matches(profile)
    if profile._archetypes then return profile._archetypes end
    local deck = math.max(1, profile.deck_size or 52)
    local dollars = num(G and G.GAME and G.GAME.dollars, 0)
    local matches = {}
    local function add(name, score, pieces)
        local m = { name = name, score = clamp(round(score), 0, 99),
                    pieces = pieces or {}, missing = {}, missing_keys = {} }
        matches[#matches + 1] = m
        return m
    end
    local function missing(m, label, keys)
        if not profile_any(profile, keys) then
            m.missing[#m.missing + 1] = label
            for _, key in ipairs(keys) do m.missing_keys[key] = true end
        end
    end
    local function hand_level(name) return num(profile.hand_levels[name], 1) end

    local face = add("Face/Baron",
        18 + 34 * math.min(1, profile.faces / 18) + 14 * math.min(1, profile.kings / 6)
        + (profile_has(profile, "j_baron") and 22 or 0)
        + (profile_has(profile, "j_triboulet") and 24 or 0)
        + (profile_has(profile, "j_photograph") and 10 or 0)
        + (profile_has(profile, "j_sock_and_buskin") and 12 or 0)
        + (profile_has(profile, "j_pareidolia") and 10 or 0),
        { j_baron=true, j_triboulet=true, j_photograph=true,
          j_sock_and_buskin=true, j_pareidolia=true, j_mime=true })
    missing(face, "Baron/Triboulet", { "j_baron", "j_triboulet" })
    missing(face, "face retrigger", { "j_sock_and_buskin", "j_mime", "j_selzer" })

    local steel = add("Steel held-card",
        10 + 18 * math.min(1, profile.steel / 4) + 12 * math.min(1, profile.kings / 6)
        + (profile_has(profile, "j_baron") and 24 or 0)
        + (profile_has(profile, "j_mime") and 20 or 0)
        + (profile_has(profile, "j_steel_joker") and 16 or 0),
        { j_baron=true, j_mime=true, j_steel_joker=true, j_blueprint=true, j_brainstorm=true })
    missing(steel, "Steel cards/Mime", { "j_mime", "j_steel_joker" })
    missing(steel, "Baron", { "j_baron" })

    local flush = add("Flush/suit",
        14 + 38 * math.min(1, (profile.top_suit_count or 0) / 22)
        + 6 * math.min(3, hand_level("Flush") - 1)
        + (profile_has(profile, "j_tribe") and 20 or 0)
        + (profile_any(profile, { "j_ancient", "j_bloodstone", "j_arrowhead", "j_onyx_agate" }) and 12 or 0)
        + (profile_any(profile, { "j_smeared", "j_four_fingers" }) and 10 or 0),
        { j_tribe=true, j_ancient=true, j_bloodstone=true, j_arrowhead=true,
          j_onyx_agate=true, j_smeared=true, j_four_fingers=true })
    missing(flush, "suit XMult", { "j_tribe", "j_ancient", "j_bloodstone" })
    missing(flush, "suit fixing", { "j_smeared", "j_four_fingers" })

    local small = add("Pair/small-hand",
        22 + 7 * math.min(3, math.max(hand_level("Pair"), hand_level("High Card")) - 1)
        + (profile_has(profile, "j_duo") and 18 or 0)
        + (profile_has(profile, "j_half") and 10 or 0)
        + (profile_has(profile, "j_hanging_chad") and 14 or 0)
        + (profile_has(profile, "j_hack") and 10 or 0)
        + (profile_has(profile, "j_splash") and 8 or 0)
        + 8 * math.min(2, profile.retrigger_count),
        { j_duo=true, j_half=true, j_hanging_chad=true, j_hack=true,
          j_splash=true, j_selzer=true, j_dusk=true })
    missing(small, "small-hand XMult", { "j_duo", "j_card_sharp", "j_acrobat" })
    missing(small, "retrigger", { "j_hanging_chad", "j_hack", "j_selzer", "j_dusk" })

    local straight = add("Straight",
        16 + 7 * math.min(3, hand_level("Straight") - 1)
        + (profile_has(profile, "j_order") and 20 or 0)
        + (profile_has(profile, "j_runner") and 14 or 0)
        + (profile_has(profile, "j_shortcut") and 14 or 0)
        + (profile_has(profile, "j_four_fingers") and 12 or 0),
        { j_order=true, j_runner=true, j_shortcut=true, j_four_fingers=true })
    missing(straight, "Straight XMult", { "j_order" })
    missing(straight, "consistency", { "j_shortcut", "j_four_fingers" })

    local scaling = add("Scaling XMult",
        18 + 16 * math.min(2, profile.xmult_count) + 10 * math.min(3, profile.scaling_count)
        + 8 * math.min(1, profile.enhanced / 16)
        + (profile_has(profile, "j_blueprint") and 14 or 0)
        + (profile_has(profile, "j_brainstorm") and 14 or 0),
        { j_blueprint=true, j_brainstorm=true, j_constellation=true, j_hologram=true,
          j_vampire=true, j_lucky_cat=true, j_campfire=true, j_caino=true, j_yorick=true })
    missing(scaling, "XMult", { "j_constellation", "j_hologram", "j_vampire",
        "j_lucky_cat", "j_campfire", "j_blueprint", "j_brainstorm" })
    missing(scaling, "copy/retrigger", { "j_blueprint", "j_brainstorm",
        "j_mime", "j_sock_and_buskin", "j_hanging_chad" })

    local econ = add("Economy into power",
        16 + 26 * math.min(1, dollars / 50) + 12 * math.min(2, profile.economy_count)
        + (profile.has_xmult and 16 or 0),
        { j_golden=true, j_rocket=true, j_egg=true, j_to_the_moon=true,
          j_cloud_9=true, j_delayed_grat=true })
    missing(econ, "economy Joker", { "j_golden", "j_rocket", "j_egg", "j_to_the_moon" })
    missing(econ, "spending target XMult", { "j_blueprint", "j_brainstorm",
        "j_constellation", "j_hologram", "j_campfire" })

    table.sort(matches, function(a, b) return a.score > b.score end)
    profile._archetypes = matches
    return matches
end

local function candidate_plays(cards)
    local out, seen = {}, {}
    local index_of = {}
    for i, c in ipairs(cards) do index_of[c] = i end
    local function add(subset)
        if not subset or #subset == 0 or #subset > 5 then return end
        local ids = {}
        for _, c in ipairs(subset) do ids[#ids + 1] = index_of[c] or 0 end
        table.sort(ids)
        local key = table.concat(ids, ",")
        if not seen[key] then
            seen[key] = true
            out[#out + 1] = subset
        end
    end
    local function card_value(c)
        return num(c.base and c.base.nominal, 0) + (enhancement(c) and 8 or 0)
    end
    local sorted = {}
    for _, c in ipairs(cards) do sorted[#sorted + 1] = c end
    table.sort(sorted, function(a, b) return card_value(a) > card_value(b) end)
    for size = 1, math.min(5, #sorted) do
        local subset = {}
        for i = 1, size do subset[#subset + 1] = sorted[i] end
        add(subset)
    end
    for i = 1, #cards do
        for j = i + 1, #cards do add({ cards[i], cards[j] }) end
    end
    local by_rank, by_suit = {}, {}
    for _, c in ipairs(cards) do
        local r, s = rank(c), suit(c)
        if r then
            by_rank[r] = by_rank[r] or {}
            by_rank[r][#by_rank[r] + 1] = c
        end
        if s and not is_stone(c) then
            by_suit[s] = by_suit[s] or {}
            by_suit[s][#by_suit[s] + 1] = c
        end
    end
    local pair_groups, trip_groups = {}, {}
    for r, group in pairs(by_rank) do
        table.sort(group, function(a, b) return card_value(a) > card_value(b) end)
        for size = 2, math.min(5, #group) do
            local subset = {}
            for i = 1, size do subset[#subset + 1] = group[i] end
            add(subset)
        end
        if #group >= 2 then pair_groups[#pair_groups + 1] = { rank = r, cards = group } end
        if #group >= 3 then trip_groups[#trip_groups + 1] = { rank = r, cards = group } end
    end
    table.sort(pair_groups, function(a, b) return a.rank > b.rank end)
    for i = 1, math.min(6, #pair_groups) do
        for j = i + 1, math.min(6, #pair_groups) do
            local subset = { pair_groups[i].cards[1], pair_groups[i].cards[2],
                             pair_groups[j].cards[1], pair_groups[j].cards[2] }
            add(subset)
            for _, c in ipairs(sorted) do
                if c ~= subset[1] and c ~= subset[2] and c ~= subset[3] and c ~= subset[4] then
                    add({ subset[1], subset[2], subset[3], subset[4], c })
                    break
                end
            end
        end
    end
    for _, trip in ipairs(trip_groups) do
        for _, pair in ipairs(pair_groups) do
            if pair.rank ~= trip.rank then
                add({ trip.cards[1], trip.cards[2], trip.cards[3],
                      pair.cards[1], pair.cards[2] })
            end
        end
    end
    for _, group in pairs(by_suit) do
        table.sort(group, function(a, b) return card_value(a) > card_value(b) end)
        for _, size in ipairs({ 4, 5 }) do
            if #group >= size then
                local subset = {}
                for i = 1, size do subset[#subset + 1] = group[i] end
                add(subset)
            end
        end
    end
    local best_by_rank = {}
    for r, group in pairs(by_rank) do best_by_rank[r] = group[1] end
    for start = 14, 6, -1 do
        local subset = {}
        for r = start, start - 4, -1 do
            if best_by_rank[r] then subset[#subset + 1] = best_by_rank[r] end
        end
        if #subset == 5 then add(subset) end
    end
    if best_by_rank[14] and best_by_rank[5] and best_by_rank[4]
        and best_by_rank[3] and best_by_rank[2] then
        add({ best_by_rank[14], best_by_rank[5], best_by_rank[4],
              best_by_rank[3], best_by_rank[2] })
    end
    return out
end

local BLIND_BASE = { 300, 800, 2000, 5000, 11000, 20000, 35000, 50000,
                     110000, 560000, 7200000, 300000000 }
local function blind_base(ante)
    ante = math.max(1, math.floor(num(ante, 1)))
    if BLIND_BASE[ante] then return BLIND_BASE[ante] end
    return BLIND_BASE[#BLIND_BASE] * (8 ^ (ante - #BLIND_BASE))
end

local function percentile(sorted, p)
    if #sorted == 0 then return 0 end
    local i = clamp(math.ceil(p * #sorted), 1, #sorted)
    return sorted[i]
end

local function forecast(profile)
    local ante = is_table(G and G.GAME and G.GAME.round_resets)
        and num(G.GAME.round_resets.ante, 1) or 1
    local dollars = num(G and G.GAME and G.GAME.dollars, 0)
    local resets = is_table(G and G.GAME and G.GAME.round_resets) and G.GAME.round_resets or {}
    local hands = clamp(math.floor(num(resets.hands, 4)), 1, 8)
    local discards = clamp(math.floor(num(resets.discards, 3)), 0, 8)
    local hand_size = 8
    if G and G.hand and is_table(G.hand.config) then
        hand_size = clamp(math.floor(num(G.hand.config.card_limit, 8)), 5, 10)
    end
    local joker_sig = {}
    for key, count in pairs(profile.joker_keys) do
        joker_sig[#joker_sig + 1] = key .. "x" .. count
    end
    table.sort(joker_sig)
    local key = table.concat({ ante, dollars, profile.deck_size, profile.faces,
        profile.steel, profile.glass, profile.top_suit or "", profile.top_suit_count or 0,
        profile.hand_name or "", profile.hand_level, hands, discards, hand_size,
        table.concat(joker_sig, ",") }, "|")
    if BH.forecast_key == key and BH.forecast then return BH.forecast end

    local deck = full_deck()
    if #deck < 5 then return nil end
    local seed = 2166136261
    for i = 1, #key do seed = (seed * 16777619 + key:byte(i)) % 2147483648 end
    local function rand()
        seed = (seed * 1103515245 + 12345) % 2147483648
        return seed / 2147483648
    end

    local best_scores, alt_scores, five_scores = {}, {}, {}
    local samples = 90
    for _ = 1, samples do
        local idx = {}
        for i = 1, #deck do idx[i] = i end
        local sample = {}
        for i = 1, math.min(hand_size, #deck) do
            local j = i + math.floor(rand() * (#deck - i + 1))
            idx[i], idx[j] = idx[j], idx[i]
            sample[#sample + 1] = deck[idx[i]]
        end
        local best, alt, five = 0, 0, 0
        for _, subset in ipairs(candidate_plays(sample)) do
            local est = estimate(subset)
            if est and not est.debuffed then
                if est.score > best then best = est.score end
                if est.hand_name ~= profile.hand_name and est.score > alt then alt = est.score end
                if #subset == 5 and est.score > five then five = est.score end
            end
        end
        best_scores[#best_scores + 1] = best
        alt_scores[#alt_scores + 1] = alt
        five_scores[#five_scores + 1] = five
    end
    local sorted = {}
    for _, v in ipairs(best_scores) do sorted[#sorted + 1] = v end
    table.sort(sorted)
    local median = percentile(sorted, 0.5)
    local p25 = percentile(sorted, 0.25)

    local function clear_prob(scores, target, hand_count)
        local trials, wins = 400, 0
        local discard_factor = 1 + math.min(0.18, 0.06 * discards)
        for _ = 1, trials do
            local total = 0
            for _ = 1, hand_count do
                total = total + scores[1 + math.floor(rand() * #scores)] * discard_factor
            end
            if total >= target then wins = wins + 1 end
        end
        return wins / trials
    end

    local boss_target = blind_base(ante) * 2
    local clear = clear_prob(best_scores, boss_target, hands)
    local eye = clear_prob(alt_scores, boss_target, hands)
    local psychic = clear_prob(five_scores, boss_target, hands)
    local needle_wins = 0
    for _, v in ipairs(best_scores) do if v >= boss_target then needle_wins = needle_wins + 1 end end
    local needle = needle_wins / #best_scores

    local growth = 0.10 + 0.07 * math.min(2, profile.xmult_count)
        + 0.05 * math.min(2, profile.retrigger_count)
        + 0.05 * math.min(3, profile.scaling_count)
        + 0.02 * math.min(4, math.max(0, profile.hand_level - 1))
        + (dollars >= 25 and 0.04 or 0)
    if not profile.has_xmult then growth = math.min(growth, 0.22) end
    growth = math.min(growth, 0.55)
    local current_total = median * hands
    local finish_ante = math.max(8, ante)
    local finish_target = blind_base(finish_ante) * 2
    local projected = current_total * ((1 + growth) ^ math.max(0, finish_ante - ante))
    local projected_ratio = finish_target > 0 and projected / finish_target or 0
    local needed_growth = nil
    if ante < 8 and current_total > 0 then
        needed_growth = (finish_target / current_total) ^ (1 / (8 - ante)) - 1
    end

    local top = archetype_matches(profile)[1]
    local fragility = 0
    if needle < 0.15 then fragility = fragility + 0.08 end
    if eye < 0.45 then fragility = fragility + 0.06 end
    if psychic < 0.45 then fragility = fragility + 0.04 end
    local worth = 0.45 * clear + 0.35 * math.min(1, projected_ratio)
        + 0.20 * (top and top.score / 100 or 0) - fragility

    local verdict, reason
    if clear < 0.35 and ante >= 2 then
        verdict, reason = "Desperate", "survival first; spend and take variance"
    elseif worth >= 0.68 and clear >= 0.65 then
        verdict, reason = "Pursue", "survival and scaling both look live"
    elseif top and top.score >= 45 and projected_ratio >= 0.55 then
        verdict = "Pursue with fix"
        reason = "missing " .. (top.missing[1] or "scaling")
    elseif ante >= 3 and projected_ratio < 0.5 then
        verdict, reason = "Pivot", "current direction projects short of Ante 8"
    else
        verdict, reason = "Keep options open", "priors are not committed yet"
    end
    if not profile.has_xmult and ante >= 3 and verdict == "Pursue" then
        verdict, reason = "Pursue with fix", "missing XMult"
    end

    local result = {
        ante = ante, median = median, p25 = p25, clear = clear, needle = needle,
        eye = eye, psychic = psychic, growth = growth, needed_growth = needed_growth,
        projected_ratio = projected_ratio, finish_ante = finish_ante,
        worth = worth, verdict = verdict, reason = reason, top = top,
    }
    BH.forecast_key, BH.forecast = key, result
    return result
end

local function forecast_lines(profile)
    local ok, f = pcall(forecast, profile)
    if not ok or not f then return {} end
    local lines = {}
    if f.top then
        local missing = #f.top.missing > 0 and (" | missing " .. table.concat(f.top.missing, ", ")) or ""
        lines[#lines + 1] = string.format("Build: %s %d/100%s", f.top.name, f.top.score, missing)
    end
    lines[#lines + 1] = string.format(
        "Forecast: clear Ante %s Boss ~%d%% | median hand %s",
        fmt(f.ante), round(f.clear * 100), fmt(round(f.median)))
    lines[#lines + 1] = string.format(
        "Boss stress: Needle %d%% | Eye %d%% | Psychic %d%%",
        round(f.needle * 100), round(f.eye * 100), round(f.psychic * 100))
    if f.needed_growth then
        lines[#lines + 1] = string.format(
            "Ante 8: projected %.2fx target | need %d%%/Ante, capacity ~%d%%",
            f.projected_ratio, round(f.needed_growth * 100), round(f.growth * 100))
    else
        lines[#lines + 1] = string.format(
            "Endless: projected %.2fx current Boss target | growth capacity ~%d%%/Ante",
            f.projected_ratio, round(f.growth * 100))
    end
    lines[#lines + 1] = "Verdict: " .. f.verdict .. " - " .. f.reason .. "."
    return lines
end

local SHOP_RATINGS = {
    j_blueprint={95,"copies your best Joker"}, j_brainstorm={94,"copies leftmost Joker"},
    j_caino={96,"legendary XMult scaling"}, j_triboulet={95,"legendary face XMult"},
    j_yorick={93,"legendary XMult scaling"}, j_chicot={88,"disables Boss Blinds"},
    j_perkeo={90,"Negative consumable copies"},
    j_constellation={82,"scaling XMult with Planets"}, j_hologram={82,"scaling XMult"},
    j_vampire={80,"scaling XMult, eats enhancements"}, j_lucky_cat={80,"scaling XMult"},
    j_campfire={82,"scaling XMult"}, j_throwback={78,"scaling XMult"},
    j_glass={78,"scaling XMult from Glass breaks"}, j_hit_the_road={76,"scaling XMult"},
    j_steel_joker={76,"XMult from Steel cards"}, j_stencil={74,"XMult from empty slots"},
    j_baseball={80,"XMult per Uncommon"}, j_duo={72,"X2 with Pair"},
    j_trio={74,"X3 with Trips"}, j_family={76,"X4 with Quads"},
    j_order={74,"X3 with Straight"}, j_tribe={74,"X2 with Flush"},
    j_card_sharp={78,"X3 on repeat hand type"}, j_acrobat={70,"X3 on final hand"},
    j_cavendish={72,"X3, small extinction risk"}, j_blackboard={72,"X3 black-suit held hand"},
    j_flower_pot={70,"X3 with all suits"}, j_seeing_double={72,"X2 Club + other suit"},
    j_drivers_license={76,"X3 with 16+ enhanced cards"},
    j_baron={84,"X1.5 per held King"}, j_mime={82,"retriggers held cards"},
    j_sock_and_buskin={78,"retriggers face cards"}, j_hanging_chad={76,"retriggers first card twice"},
    j_dusk={72,"retriggers on final hand"}, j_selzer={74,"temporary full retrigger"},
    j_hack={68,"retriggers 2-5"}, j_photograph={74,"X2 first face card"},
    j_ancient={72,"X1.5 rotating suit"}, j_idol={70,"X2 specific card"},
    j_bloodstone={68,"chance X2 Hearts"}, j_arrowhead={66,"+50 Chips per Spade"},
    j_onyx_agate={66,"+7 Mult per Club"}, j_rough_gem={58,"money from Diamonds"},
    j_stuntman={72,"huge +250 Chips"}, j_blue_joker={64,"Chips from deck size"},
    j_bull={64,"Chips from money"}, j_bootstraps={66,"Mult from money"},
    j_banner={62,"Chips from discards"}, j_square={66,"scaling Chips"},
    j_runner={64,"scaling Chips with Straights"}, j_castle={64,"scaling Chips"},
    j_wee={66,"scaling Chips on 2s"}, j_ice_cream={58,"big early Chips, decays"},
    j_green_joker={68,"scaling Mult"}, j_red_card={64,"scaling Mult from packs"},
    j_flash={64,"scaling Mult from rerolls"}, j_trousers={66,"scaling Mult, Two Pair"},
    j_ride_the_bus={62,"scaling Mult, avoid faces"}, j_fortune_teller={62,"scaling Mult, Tarots"},
    j_popcorn={56,"big early Mult, decays"}, j_gros_michel={60,"+15 Mult, extinction risk"},
    j_half={58,"+20 Mult on small hands"}, j_abstract={58,"Mult per Joker"},
    j_supernova={60,"Mult from hand history"}, j_swashbuckler={60,"Mult from sell values"},
    j_erosion={62,"Mult as deck thins"}, j_mystic_summit={54,"+15 Mult at 0 discards"},
    j_misprint={52,"random +0-23 Mult"}, j_joker={50,"reliable +4 Mult"},
    j_egg={62,"grows sell value"}, j_golden={60,"+$4 per round"},
    j_cloud_9={60,"money from 9s"}, j_rocket={64,"growing money"},
    j_to_the_moon={58,"extra interest"}, j_delayed_grat={56,"money for unused discards"},
    j_credit_card={48,"go into debt for key buys"}, j_chaos={62,"free reroll each shop"},
    j_burglar={70,"+3 Hands, no discards"}, j_juggler={64,"+1 hand size"},
    j_troubadour={66,"+2 hand size, -1 Hand"}, j_merry_andy={64,"+3 discards, -1 hand size"},
    j_drunkard={56,"+1 discard"}, j_four_fingers={72,"4-card Flush/Straight"},
    j_shortcut={68,"gapped Straights"}, j_splash={58,"every played card scores"},
    j_pareidolia={66,"all cards are faces"}, j_smeared={68,"suits merge in pairs"},
    j_showman={58,"duplicates can appear"}, j_astronomer={66,"free Planets in shop"},
    j_cartomancer={64,"Tarot each Blind"}, j_burnt={66,"levels first discard hand"},
    j_dna={68,"copies first single-card play"}, j_invisible={70,"copies a Joker after 2 rounds"},
    j_certificate={58,"sealed card each round"}, j_satellite={58,"money from Planets used"},
    j_gift={54,"raises sell values"}, j_diet_cola={56,"Double Tag when sold"},
    j_luchador={58,"sell to disable Boss"}, j_mr_bones={62,"survive one failed Blind"},
    j_space={60,"chance to level played hand"}, j_hiker={66,"permanent Chips on scored cards"},
    j_oops={62,"doubles listed probabilities"},
}

local function rate_shop_card(card, profile)
    local key = center_key(card)
    local set = is_table(card.ability) and card.ability.set or ""
    local cost = num(card.cost, 0)
    local rating, reason
    local known = SHOP_RATINGS[key]
    if known then
        rating, reason = known[1], known[2]
    elseif set == "Joker" then
        local rarity = card.config and card.config.center and card.config.center.rarity or 1
        rating = ({ [1]=52, [2]=62, [3]=74, [4]=90 })[rarity] or 55
        reason = "unrated Joker; check synergy"
    elseif set == "Voucher" then
        local voucher_ratings = {
            v_overstock=82, v_overstock_plus=84, v_clearance_sale=78, v_liquidation=82,
            v_hone=70, v_glow_up=76, v_reroll_surplus=72, v_reroll_glut=76,
            v_crystal_ball=72, v_omen_globe=76, v_telescope=74, v_observatory=84,
            v_grabber=76, v_nacho_tong=80, v_wasteful=72, v_recyclomancy=76,
            v_tarot_merchant=68, v_tarot_tycoon=74, v_planet_merchant=68,
            v_planet_tycoon=74, v_seed_money=74, v_money_tree=80,
            v_blank=45, v_antimatter=88, v_magic_trick=58, v_illusion=62,
            v_hieroglyph=66, v_petroglyph=66, v_directors_cut=68, v_retcon=72,
            v_paint_brush=72, v_palette=76,
        }
        rating = voucher_ratings[key] or 62
        reason = "permanent run upgrade"
    elseif set == "Booster" then
        if key:find("buffoon") then rating, reason = 68, "Joker choices"
        elseif key:find("arcana") then rating, reason = 62, "Tarot choices"
        elseif key:find("celestial") then rating, reason = 62, "Planet choices"
        elseif key:find("spectral") then rating, reason = 66, "high-impact Spectral"
        elseif key:find("standard") then rating, reason = 52, "deck additions"
        else rating, reason = 58, "pack value depends on need" end
        if key:find("mega") then rating = rating + 8
        elseif key:find("jumbo") then rating = rating + 4 end
    elseif set == "Planet" then
        rating, reason = 58, "levels a hand type"
    elseif set == "Tarot" then
        rating, reason = 56, "deck fixing / enhancement"
    elseif set == "Spectral" then
        rating, reason = 66, "powerful, check downside"
    else
        rating, reason = 50, "situational"
    end

    if is_table(card.edition) then
        if card.edition.negative then rating, reason = rating + 18, reason .. "; Negative slot"
        elseif card.edition.polychrome then rating, reason = rating + 12, reason .. "; Polychrome X1.5"
        elseif card.edition.holo then rating = rating + 6
        elseif card.edition.foil then rating = rating + 4 end
    end
    if set == "Joker" and not profile.has_xmult and XMULT_JOKERS[key] then
        rating = rating + 8
        reason = reason .. "; fills XMult gap"
    end
    if set == "Joker" then
        local top = archetype_matches(profile)[1]
        if top and top.score >= 40 and top.pieces[key] then
            rating = rating + 6
            reason = reason .. "; fits " .. top.name
        end
        if top and top.missing_keys[key] then
            rating = rating + 8
            reason = reason .. "; missing piece"
        end
    end
    if set == "Joker" and G and G.jokers and is_table(G.jokers.config) then
        local slots = num(G.jokers.config.card_limit, 5) - #jokers()
        local negative = is_table(card.edition) and card.edition.negative
        if slots <= 0 and not negative then
            rating = rating - 14
            reason = reason .. "; needs a sell first"
        end
    end
    rating = rating - math.max(0, cost - 6)
    return clamp(round(rating), 1, 99), reason, cost
end

local function shop_lines(profile)
    local lines = {}
    local dollars = num(G.GAME and G.GAME.dollars, 0)
    local reroll = num(current_round().reroll_cost, 5)
    local slots = G.jokers and is_table(G.jokers.config)
        and (num(G.jokers.config.card_limit, 5) - #jokers()) or 0
    lines[#lines + 1] = string.format("Shop: $%s | reroll $%s | Joker slots %s",
        fmt(dollars), fmt(reroll), fmt(slots))

    local offers = {}
    for _, area in ipairs({ G.shop_jokers, G.shop_vouchers, G.shop_booster }) do
        for _, card in ipairs(area_cards(area)) do
            local rating, reason, cost = rate_shop_card(card, profile)
            offers[#offers + 1] = { card=card, rating=rating, reason=reason, cost=cost }
        end
    end
    table.sort(offers, function(a, b) return a.rating > b.rating end)
    for i = 1, math.min(4, #offers) do
        local o = offers[i]
        lines[#lines + 1] = string.format("%d. %s $%s [%d] %s",
            i, card_name(o.card), fmt(o.cost), o.rating, o.reason)
    end

    local best = offers[1]
    if best and best.rating >= 72 and dollars >= best.cost then
        local after = dollars - best.cost
        if after >= 25 or best.rating >= 84 or dollars < 25 then
            lines[#lines + 1] = "Advice: buy " .. card_name(best.card) .. "."
        else
            lines[#lines + 1] = "Advice: " .. card_name(best.card)
                .. " is good, but buying breaks $25 interest."
        end
    elseif dollars >= 25 and reroll <= 6 and slots > 0 and not profile.has_xmult then
        lines[#lines + 1] = "Advice: reroll once hunting XMult; keep $25 if possible."
    elseif dollars < 25 then
        lines[#lines + 1] = "Advice: skip weak buys and rebuild toward $25."
    else
        lines[#lines + 1] = "Advice: no must-buy. Save or take a cheap pack."
    end
    for _, line in ipairs(forecast_lines(profile)) do lines[#lines + 1] = line end
    lines[#lines + 1] = build_tip(profile)
    return lines
end

local function discard_advice(best, remaining, hands_left, discards_left)
    if discards_left <= 0 then return "No discards left: play for maximum score." end
    if hands_left <= 1 then return "Final hand: do not discard unless it cannot win." end
    local cards = hand_cards()
    local keep = {}
    -- Keep pairs/trips, four-flushes, and high/enhanced cards.
    local rank_count, suit_count = {}, {}
    for _, c in ipairs(cards) do
        rank_count[rank(c)] = (rank_count[rank(c)] or 0) + 1
        if suit(c) then suit_count[suit(c)] = (suit_count[suit(c)] or 0) + 1 end
    end
    for _, c in ipairs(cards) do
        if rank_count[rank(c)] >= 2 then keep[c] = true end
        if suit(c) and suit_count[suit(c)] >= 4 and not is_stone(c) then keep[c] = true end
        if enhancement(c) == "m_steel" or enhancement(c) == "m_glass" then keep[c] = true end
        if rank(c) == 14 then keep[c] = true end
    end
    local discard = {}
    local sorted = {}
    for _, c in ipairs(cards) do sorted[#sorted + 1] = c end
    table.sort(sorted, function(a, b)
        local av = num(a.base and a.base.nominal, 0) + (enhancement(a) and 8 or 0)
        local bv = num(b.base and b.base.nominal, 0) + (enhancement(b) and 8 or 0)
        return av < bv
    end)
    for _, c in ipairs(sorted) do
        if not keep[c] and #discard < 5 then discard[#discard + 1] = c end
    end
    BH.suggested_discard = discard
    if #discard == 0 then return "Discard: hand is already connected; play it." end
    local pace = remaining and hands_left > 0 and (remaining / hands_left) or 0
    if best and best.score >= pace then
        return "Play now; only discard if chasing a bigger hand."
    end
    return "Discard " .. cards_label(discard) .. " to hunt a stronger hand."
end

local BOSS_TIPS = {
    bl_eye = "Boss: no repeat hand types. Vary your plays.",
    bl_mouth = "Boss: only one hand type all round. Commit carefully.",
    bl_plant = "Boss: face cards debuffed. Lean on number cards.",
    bl_club = "Boss: Clubs debuffed.", bl_goad = "Boss: Spades debuffed.",
    bl_window = "Boss: Diamonds debuffed.", bl_head = "Boss: Hearts debuffed.",
    bl_flint = "Boss: base Chips/Mult halved. Card/Joker value matters more.",
    bl_psychic = "Boss: must play 5 cards.", bl_needle = "Boss: only 1 hand. Build one huge play.",
    bl_water = "Boss: 0 discards. Hand quality matters.",
    bl_manacle = "Boss: -1 hand size.", bl_hook = "Boss: discards 2 random cards per play.",
    bl_ox = "Boss: most-played hand wipes money. Avoid it if rich.",
    bl_arm = "Boss: played hand loses a level.",
    bl_pillar = "Boss: cards played this Ante are debuffed.",
    bl_heart = "Boss: a random Joker is disabled each hand.",
    bl_leaf = "Boss: all cards debuffed until you sell a Joker.",
    bl_bell = "Boss: one card is forced into every selection.",
    bl_acorn = "Boss: Jokers flip and shuffle; order becomes uncertain.",
    bl_vessel = "Boss: very large target. Bring XMult.",
    bl_wall = "Boss: extra-large target.",
    bl_serpent = "Boss: draw exactly 3 after play/discard.",
    bl_tooth = "Boss: lose $1 per card played; small hands save money.",
    bl_fish = "Boss: draws after a play are face down.",
    bl_house = "Boss: first hand is face down.",
    bl_wheel = "Boss: some draws are face down.",
    bl_mark = "Boss: face cards are drawn face down.",
}

local function boss_tip()
    local blind = G and is_table(G.GAME) and G.GAME.blind or nil
    local key = blind and blind.config and blind.config.blind and blind.config.blind.key
    if not key and G and is_table(G.GAME) and is_table(G.GAME.round_resets)
        and is_table(G.GAME.round_resets.blind_choices) then
        key = G.GAME.round_resets.blind_choices.Boss
    end
    if key and BOSS_TIPS[key] then return BOSS_TIPS[key] end
    if blind and blind.name and blind.boss then return "Boss: " .. tostring(blind.name) end
    return nil
end

-- ---------------------------------------------------------------------------
-- Overlay content
-- ---------------------------------------------------------------------------

local function next_draws_line()
    local deck = area_cards(G and G.deck)
    local out = {}
    for i = 0, math.min(5, #deck) - 1 do
        out[#out + 1] = card_label(deck[#deck - i])
    end
    if #out == 0 then return "Next draws: deck empty" end
    return "Next draws (cheat): " .. table.concat(out, " ")
end

local function build_lines()
    local lines = { "Helper [F8]  Next draws [F9]" }
    if not G or not is_table(G.GAME) or not G.STAGE or not G.STAGES
        or G.STAGE ~= G.STAGES.RUN then
        lines[#lines + 1] = "Start a run for live advice."
        lines[#lines + 1] = "Score estimates are approximate for"
        lines[#lines + 1] = "chance, copy and modded Joker effects."
        return lines
    end

    local profile = build_profile()
    local state = G.STATE
    local states = G.STATES or {}
    local cr = current_round()
    local ante = is_table(G.GAME.round_resets) and num(G.GAME.round_resets.ante, 1) or 1

    if state == states.SELECTING_HAND then
        local blind = G.GAME.blind or {}
        local target = num(blind.chips, 0)
        local scored = num(G.GAME.chips, 0)
        local remaining = math.max(0, target - scored)
        local hands_left = math.max(1, num(cr.hands_left, 1))
        local discards_left = num(cr.discards_left, 0)
        lines[#lines + 1] = string.format("Ante %s | %s / %s | need %s",
            fmt(ante), fmt(scored), fmt(target), fmt(remaining))
        lines[#lines + 1] = string.format("Hands %s | Discards %s | $%s | pace %s/hand",
            fmt(hands_left), fmt(discards_left), fmt(num(G.GAME.dollars, 0)),
            fmt(math.ceil(remaining / hands_left)))

        local selected = G.hand and G.hand.highlighted or {}
        if #selected > 0 then
            lines[#lines + 1] = estimate_line("Selected", estimate(selected))
            lines[#lines + 1] = "  " .. cards_label(selected)
        else
            lines[#lines + 1] = "Selected: none"
        end

        BH.best_cards = {}
        BH.sufficient_cards = {}
        BH.suggested_discard = {}
        local best, sufficient = best_play()
        BH.best_cards = best and best.cards or {}
        BH.sufficient_cards = sufficient and sufficient.cards or {}
        local discard_line = discard_advice(best, remaining, hands_left, discards_left)
        if best then
            lines[#lines + 1] = estimate_line("Best", best)
            lines[#lines + 1] = "  " .. cards_label(best.cards)
        end
        if sufficient and best and sufficient.score < best.score then
            lines[#lines + 1] = estimate_line("Cheapest win", sufficient)
            lines[#lines + 1] = "  " .. cards_label(sufficient.cards)
            lines[#lines + 1] = "Advice: play the cheapest win and bank hands."
        elseif best and best.score >= remaining then
            lines[#lines + 1] = "Advice: best play should clear the Blind."
        elseif best and best.score >= remaining / hands_left then
            lines[#lines + 1] = "Advice: on pace. Play unless a discard is clearly better."
        else
            lines[#lines + 1] = "Advice: behind pace."
            lines[#lines + 1] = discard_line
        end
        if discards_left > 0 and not (best and best.score < remaining / hands_left) then
            lines[#lines + 1] = discard_line
        end
        if best and next(best.notes) then
            local notes = {}
            for note in pairs(best.notes) do notes[#notes + 1] = note end
            table.sort(notes)
            lines[#lines + 1] = "Note: " .. table.concat(notes, "; ")
        end
        local tip = boss_tip()
        if tip then lines[#lines + 1] = tip end
        if config.show_next_draws then lines[#lines + 1] = next_draws_line() end
    elseif state == states.SHOP then
        if config.show_shop_tips then
            for _, line in ipairs(shop_lines(profile)) do lines[#lines + 1] = line end
        else
            lines[#lines + 1] = "Shop tips disabled."
        end
        local tip = boss_tip()
        if tip then lines[#lines + 1] = tip end
    elseif state == states.BLIND_SELECT then
        lines[#lines + 1] = string.format("Ante %s | $%s | Jokers %s",
            fmt(ante), fmt(num(G.GAME.dollars, 0)), fmt(#jokers()))
        local tip = boss_tip()
        if tip then lines[#lines + 1] = tip end
        lines[#lines + 1] = "Skip only for a strong Tag or a bad matchup;"
        lines[#lines + 1] = "shops and money usually beat skipping early."
        for _, line in ipairs(forecast_lines(profile)) do lines[#lines + 1] = line end
        lines[#lines + 1] = build_tip(profile)
    elseif state == states.TAROT_PACK or state == states.PLANET_PACK
        or state == states.SPECTRAL_PACK or state == states.STANDARD_PACK
        or state == states.BUFFOON_PACK then
        lines[#lines + 1] = "Pack choices, best first:"
        local offers = {}
        for _, card in ipairs(area_cards(G.pack_cards)) do
            local rating, reason = rate_shop_card(card, profile)
            offers[#offers + 1] = { card=card, rating=rating, reason=reason }
        end
        table.sort(offers, function(a, b) return a.rating > b.rating end)
        for i, offer in ipairs(offers) do
            lines[#lines + 1] = string.format("%d. %s [%d] %s",
                i, card_name(offer.card), offer.rating, offer.reason)
        end
        lines[#lines + 1] = build_tip(profile)
    else
        lines[#lines + 1] = string.format("Ante %s | $%s | Jokers %s",
            fmt(ante), fmt(num(G.GAME.dollars, 0)), fmt(#jokers()))
        if profile.hand_name then
            lines[#lines + 1] = "Focus hand: " .. profile.hand_name
                .. " Lv" .. fmt(profile.hand_level)
        end
        lines[#lines + 1] = build_tip(profile)
        if config.show_next_draws then lines[#lines + 1] = next_draws_line() end
    end
    return lines
end

-- ---------------------------------------------------------------------------
-- Integrated native UI
-- ---------------------------------------------------------------------------

local function wrap_lines(lines)
    local out = {}
    for _, line in ipairs(lines) do
        local current = ""
        for word in tostring(line):gmatch("%S+") do
            if current == "" then
                current = word
            elseif #current + 1 + #word <= 72 then
                current = current .. " " .. word
            else
                out[#out + 1] = current
                current = "  " .. word
            end
        end
        out[#out + 1] = current
    end
    return out
end

local function shallow_signature_value(v)
    if type(v) == "number" or type(v) == "string" or type(v) == "boolean" then
        return tostring(v)
    end
    return ""
end

local function make_signature()
    local parts = {}
    local function add(v) parts[#parts + 1] = tostring(v) end
    add(G and G.STATE); add(G and G.STAGE)
    add(config.enabled); add(config.show_next_draws); add(config.show_shop_tips)
    if G and is_table(G.GAME) then
        add(G.GAME.dollars); add(G.GAME.chips)
        local cr = current_round()
        add(cr.hands_left); add(cr.discards_left); add(cr.reroll_cost)
        add(G.GAME.blind and G.GAME.blind.chips)
    end
    for _, c in ipairs(hand_cards()) do
        add(tostring(c)); add(center_key(c)); add(c.debuff); add(c.highlighted)
    end
    for _, j in ipairs(jokers()) do
        add(tostring(j)); add(center_key(j)); add(j.debuff)
        if is_table(j.ability) then
            add(j.ability.mult); add(j.ability.x_mult)
            if is_table(j.ability.extra) then
                local keys = {}
                for k in pairs(j.ability.extra) do keys[#keys + 1] = k end
                table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
                for _, k in ipairs(keys) do
                    add(k); add(shallow_signature_value(j.ability.extra[k]))
                end
            end
        end
    end
    for _, area in ipairs({ G and G.shop_jokers, G and G.shop_vouchers,
                            G and G.shop_booster, G and G.pack_cards }) do
        for _, c in ipairs(area_cards(area)) do
            add(tostring(c)); add(center_key(c)); add(c.cost)
        end
    end
    if config.show_next_draws then
        local deck = area_cards(G and G.deck)
        add(#deck)
        for i = 0, math.min(5, #deck) - 1 do add(tostring(deck[#deck - i])) end
    end
    return table.concat(parts, "|")
end

local function remove_ui()
    if BH.ui and BH.ui.remove then pcall(function() BH.ui:remove() end) end
    BH.ui = nil
    BH.ui_signature = nil
end

local function select_cards(cards)
    if not G or not G.hand or not G.STATES or G.STATE ~= G.STATES.SELECTING_HAND then return end
    if not cards or #cards == 0 then return end
    G.hand:unhighlight_all()
    for _, card in ipairs(cards) do
        G.hand:add_to_highlighted(card, true)
    end
    if G.hand.parse_highlighted then G.hand:parse_highlighted() end
    BH.signature = nil
end

if G and is_table(G.FUNCS) then
    G.FUNCS.balatro_helper_select_best = function()
        select_cards(#BH.sufficient_cards > 0 and BH.sufficient_cards or BH.best_cards)
    end
    G.FUNCS.balatro_helper_select_discard = function()
        select_cards(BH.suggested_discard)
    end
end

local function helper_definition()
    local rows = {}
    local max_lines = 9
    for i = 1, math.min(max_lines, #BH.lines) do
        rows[#rows + 1] = { n = G.UIT.R, config = { align = "cl", padding = 0.01 }, nodes = {
            { n = G.UIT.T, config = {
                text = BH.lines[i],
                scale = i == 1 and 0.38 or 0.32,
                colour = i == 1 and G.C.GREEN or G.C.UI.TEXT_LIGHT,
                shadow = true,
            } },
        } }
    end
    if G.STATE == G.STATES.SELECTING_HAND and UIBox_button then
        rows[#rows + 1] = { n = G.UIT.R, config = { align = "cm", padding = 0.04 }, nodes = {
            UIBox_button({
                id = "balatro_helper_best",
                label = { "Select best" },
                button = "balatro_helper_select_best",
                colour = G.C.GREEN,
                minw = 2.4,
                minh = 0.55,
                scale = 0.35,
            }),
            { n = G.UIT.B, config = { w = 0.15, h = 0.1 } },
            UIBox_button({
                id = "balatro_helper_discard",
                label = { "Select discard" },
                button = "balatro_helper_select_discard",
                colour = G.C.RED,
                minw = 2.7,
                minh = 0.55,
                scale = 0.35,
            }),
        } }
    end
    return {
        n = G.UIT.ROOT,
        config = {
            align = "cm",
            padding = 0.08,
            r = 0.1,
            colour = G.C.BLACK,
            emboss = 0.05,
        },
        nodes = {
            { n = G.UIT.C, config = { align = "cl", padding = 0.04 }, nodes = rows },
        },
    }
end

local function rebuild_ui()
    if not BH.visible or not G or not G.STAGE or not G.STAGES
        or G.STAGE ~= G.STAGES.RUN or not UIBox then
        remove_ui()
        return
    end
    local signature = table.concat(BH.lines, "\n") .. "|" .. tostring(G.STATE)
    if BH.ui and BH.ui_signature == signature then return end
    remove_ui()
    local major = G.hand or G.ROOM_ATTACH
    local ok, ui = pcall(function()
        return UIBox({
            definition = helper_definition(),
            config = {
                align = "bmi",
                offset = { x = 0, y = -1.15 },
                major = major,
                bond = "Weak",
            },
        })
    end)
    if ok then
        BH.ui = ui
        BH.ui_signature = signature
    else
        print("Balatro Helper UI error: " .. tostring(ui))
    end
end

local function refresh(force)
    local now = love and love.timer and love.timer.getTime() or 0
    if not force and now - BH.last_update < 0.2 then return end
    local signature = make_signature()
    if force or signature ~= BH.signature or now - BH.last_update > 2 then
        BH.signature = signature
        BH.last_update = now
        local ok, lines = pcall(build_lines)
        if ok and is_table(lines) then
            BH.lines = wrap_lines(lines)
        else
            BH.lines = { "Helper error", tostring(lines) }
        end
        rebuild_ui()
    elseif not BH.ui and BH.visible then
        rebuild_ui()
    end
end

local function toggle_visible()
    BH.visible = not BH.visible
    config.enabled = BH.visible
    if not BH.visible then remove_ui() end
    refresh(true)
end

local function toggle_next_draws()
    config.show_next_draws = not config.show_next_draws
    BH.visible = true
    config.enabled = true
    refresh(true)
end

if type(Game) == "table" and type(Game.update) == "function"
    and not Game.__balatro_helper_update then
    local original_update = Game.update
    Game.__balatro_helper_update = true
    function Game:update(dt, ...)
        local result = original_update(self, dt, ...)
        local ok, err = pcall(refresh, false)
        if not ok then print("Balatro Helper refresh error: " .. tostring(err)) end
        return result
    end
end

if type(Controller) == "table" and type(Controller.key_press_update) == "function"
    and not Controller.__balatro_helper_keys then
    local original_key_press = Controller.key_press_update
    Controller.__balatro_helper_keys = true
    function Controller:key_press_update(key, dt, ...)
        if key == "f8" then
            toggle_visible()
        elseif key == "f9" then
            toggle_next_draws()
        end
        return original_key_press(self, key, dt, ...)
    end
end

refresh(true)

-- Read-only debugging surface. The injector does not load external Lua.
BalatroHelper = {
    estimate = estimate,
    best_play = best_play,
    build_profile = build_profile,
    archetype_matches = archetype_matches,
    forecast = forecast,
    forecast_lines = forecast_lines,
    refresh = function() refresh(true) end,
    toggle = toggle_visible,
}
