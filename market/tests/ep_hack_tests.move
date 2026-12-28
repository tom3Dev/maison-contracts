// Esame prima del pubblico (27 dic 2026), tema "hack": i furti veri di marketplace e contratti Move rifatti sui nostri.
#[test_only]
module maison_market::ep_hack_tests {
    use std::option;
    use std::string::utf8;
    use aptos_std::ed25519;
    use aptos_framework::object::{Self, Object};
    use aptos_token_objects::token::Token;
    use maison::studio;
    use maison_market::exchange;
    use maison_market::fixtures::{sig, start, fund, bal, mint, owner_of};

    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    // un altro disegno di forma giusta (0x01 + un byte), con il suo sha3-256 calcolato qui sotto
    const NEW: vector<u8> = x"0177";

    fun key(): ed25519::SecretKey {
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(&sig(@maison), ed25519::validated_public_key_to_bytes(&pk));
        sk
    }

    fun editable(to: address): Object<Token> {
        let sk = key();
        let msg = studio::mint_message(CANVAS_HASH, 4, to, utf8(b"bait"), utf8(b""), utf8(b"T"), utf8(b"D"),
            utf8(b"https://m"), true, 0, 0, 9999);
        studio::mint(&sig(to), CANVAS, utf8(b"bait"), utf8(b""), utf8(b"T"), utf8(b"D"), utf8(b"https://m"), true, 0, 0, 9999,
            ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(&sk, msg)));
        object::address_to_object<Token>(*option::borrow(&studio::token_of(utf8(b"bait"))))
    }

    #[test]
    // K1, la metà sulla catena: ridipinta e poi messa in vendita, il compratore paga e riceve il disegno NUOVO.
    // Il contratto non ha modo di dire "l'opera che hai visto": lo deve dire il sito.
    fun k1_repaint_then_list_buyer_gets_the_new_drawing() {
        start();
        let t = editable(@0xA);
        let addr = object::object_address(&t);
        let sk = key();
        let msg = studio::edit_message(std::hash::sha3_256(NEW), 4, @0xA, addr, 0, utf8(b"T"), utf8(b"D"), utf8(b"https://m"), 0, 9999);
        studio::edit(&sig(@0xA), NEW, addr, utf8(b"T"), utf8(b"D"), utf8(b"https://m"), 0, 9999,
            ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(&sk, msg)));
        exchange::list(&sig(@0xA), t, 5000, 0, 100);
        fund(@0xB, 5000);
        exchange::buy(&sig(@0xB), exchange::last_listing(), 5000);
        assert!(owner_of(t) == @0xB && studio::canvas_of(addr) == NEW, 1);
        assert!(bal(@0xA) > 4800, 2);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison_market::exchange)]
    // DoinGud (set 2026): la stessa offerta accettata due volte
    fun doingud_same_offer_accepted_twice() {
        start();
        let t = mint(b"a", @0xA, 0);
        fund(@0xB, 1000);
        exchange::make_offer(&sig(@0xB), t, 1000, 2000);
        let o = exchange::last_offer();
        exchange::accept_offer(&sig(@0xA), o, 0);
        exchange::accept_offer(&sig(@0xB), o, 0);
    }

    #[test]
    #[expected_failure(abort_code = 6, location = maison_market::house)]
    // NiftyConnect (dic 2026), Gondi (mar 2026): vendere l'NFT di un altro
    fun niftyconnect_sell_what_is_not_yours() {
        start();
        let t = mint(b"a", @0xA, 0);
        exchange::list(&sig(@0xBAD), t, 1, 0, 100);
    }

    #[test]
    #[expected_failure(abort_code = 2, location = maison_market::exchange)]
    // OpenSea (gen 2022): l'ordine vecchio a prezzo basso rivive quando l'opera torna al venditore
    fun opensea_old_listing_does_not_come_back() {
        start();
        let t = mint(b"a", @0xA, 0);
        exchange::list(&sig(@0xA), t, 1, 0, 100);
        let old = exchange::last_listing();
        exchange::cancel(&sig(@0xA), old);
        exchange::list(&sig(@0xA), t, 5000, 0, 100);
        fund(@0xBAD, 10);
        exchange::buy(&sig(@0xBAD), old, 1);
    }

    #[test]
    #[expected_failure(abort_code = 3, location = maison::studio)]
    // MoneyMon (mag 2026): firma vuota/zero accettata
    fun moneymon_zero_signature() {
        start();
        key();
        let zero = vector[];
        let i = 0;
        while (i < 64) { zero.push_back(0u8); i = i + 1; };
        studio::start_work(&sig(@0xBAD), utf8(b"c"), 0, 9999, zero);
    }

    #[test]
    #[expected_failure(abort_code = 9, location = maison::studio)]
    // LootBot (apr 2026): lo stesso id ripetuto nell'elenco
    fun lootbot_duplicate_ids_in_a_batch() {
        start();
        let t = maison_market::fixtures::foreign_token(@0xA);
        let a = object::object_address(&t);
        studio::send_to_attic(&sig(@0xA), vector[a, a]);
    }

    #[test]
    // Cetus (mag 2025), Truebit (gen 2026): prezzi estremi, nessun overflow e le parti sommano al prezzo
    fun cetus_extreme_amounts() {
        let max = 18446744073709551615u64;
        let (r, f, s) = maison_market::house::split(max, 1250, 10000, 500);
        assert!((r as u128) + (f as u128) + (s as u128) == (max as u128), 1);
        let (r, f, s) = maison_market::house::split(1, 1250, 10000, 500);
        assert!(r == 0 && f == 0 && s == 1, 2);

    }
}
