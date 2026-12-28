// Esame prima del pubblico (27 dic): attacchi mirati che le prove di prima non coprivano (o avevano "solo letto").
#[test_only]
module maison_market::ep_attacchi_tests {
    use std::signer;
    use std::string::utf8;
    use aptos_framework::aptos_account;
    use aptos_framework::fungible_asset::FungibleStore;
    use aptos_framework::object::{Self, ObjectCore};
    use aptos_framework::primary_fungible_store;
    use maison::studio;
    use maison_market::auction;
    use maison_market::exchange;
    use maison_market::fixtures::{Self as fx, sig, bal};
    use maison_market::house;

    const A: address = @0x101;
    const B: address = @0x102;
    const C: address = @0x103;
    const X: address = @0x666;
    const APT: u64 = 100000000;
    const MAX: u64 = 18446744073709551615;

    fun world() {
        fx::start();
        fx::fund(A, 1000 * APT); fx::fund(B, 1000 * APT); fx::fund(C, 1000 * APT);
    }
    // Il proprietario "brucia" (lapide) il proprio deposito APT principale.
    fun tombstone_store(who: address) {
        if (!primary_fungible_store::primary_store_exists(who, fx::apt())) fx::fund(who, 1);
        let s = primary_fungible_store::primary_store(who, fx::apt());
        object::burn(&sig(who), s);
        assert!(object::is_burnt(object::address_to_object<FungibleStore>(object::object_address(&s))), 900);
    }

    #[test]
    // Un destinatario che prova a non poter ricevere non blocca né il rilancio né la chiusura.
    fun ep_burnt_wallet_store_blocks_nothing() {
        world();
        let t = fx::mint(b"a", A, 1000);
        auction::create(&sig(A), t, APT, APT, 0, 4600, 0, 0, 100);
        let e = object::owner(t);
        auction::bid(&sig(B), e, APT);
        tombstone_store(B); tombstone_store(A); tombstone_store(@maison); tombstone_store(@maison_market);
        auction::bid(&sig(C), e, 2 * APT);
        assert!(bal(B) == 1000 * APT, 1);
        fx::at(4600);
        auction::settle(e);
        assert!(object::owner(t) == C && bal(e) == 0, 2);
        assert!(bal(A) == 1000 * APT + 2 * APT - 2 * APT / 8 - 2 * APT / 100, 3);
        // titolare e Casa con la lapide sul deposito: il cassetto si svuota lo stesso
        studio::withdraw_royalties(&sig(A), utf8(b"a"), fx::apt());
        assert!(bal(fx::drawer(b"a")) == 0, 4);
    }

    #[test]
    // Regalare APT o oggetti a un deposito non lo blocca e non cambia i conti di nessuno.
    fun ep_gifts_to_escrow_change_nothing() {
        world();
        fx::fund(X, 10 * APT);
        let t = fx::mint(b"a", A, 0);
        auction::create(&sig(A), t, APT, 1, 0, 4600, 0, 0, 100);
        let e = object::owner(t);
        aptos_account::transfer(&sig(X), e, 5 * APT);
        object::transfer(&sig(X), fx::foreign_token(X), e);
        auction::bid(&sig(B), e, APT);
        auction::bid(&sig(C), e, APT + 1);
        assert!(bal(B) == 1000 * APT, 1);
        fx::at(4600);
        auction::settle(e);
        assert!(object::owner(t) == C && bal(e) == 5 * APT, 2);      // il regalo resta lì, di nessuno
        assert!(bal(C) == 999 * APT - 1, 3);
    }

    #[test]
    // Rete di sicurezza di settle: l'opera è sparita dal deposito (forzato con una funzione di prova del framework):
    // la puntata torna intera, anche in pausa.
    fun ep_undeliverable_artwork_refunds_the_bid() {
        world();
        let t = fx::mint(b"a", A, 500);
        auction::create(&sig(A), t, APT, 1, 0, 4600, 0, 0, 100);
        let e = object::owner(t);
        auction::bid(&sig(B), e, 7 * APT);
        object::burn_object_with_transfer(&sig(e), t);
        house::set_paused(&sig(@maison_market), true);
        assert!(!house::deliverable(e), 1);
        fx::at(4600);
        auction::settle(e);
        assert!(bal(B) == 1000 * APT && bal(e) == 0 && !auction::is_auction(e), 2);
    }

    #[test]
    // Chi ha pubblicato possiede l'oggetto "casa" dello studio: metterci la lapide non ferma conii né vendite.
    fun ep_publisher_tombstone_on_house_is_harmless() {
        world();
        let h = object::address_to_object<ObjectCore>(object::create_object_address(&@maison, b"maison-house"));
        object::burn(&sig(@maison), h);
        let t = fx::mint(b"a", A, 500);
        exchange::list(&sig(A), t, APT, 0, 100);
        exchange::buy(&sig(B), object::owner(t), APT);
        assert!(object::owner(t) == B, 1);
    }

    #[test]
    #[expected_failure]
    fun ep_publisher_cannot_transfer_house() {
        world();
        let h = object::address_to_object<ObjectCore>(object::create_object_address(&@maison, b"maison-house"));
        object::transfer(&sig(@maison), h, X);
    }

    #[test]
    #[expected_failure]
    fun ep_transfer_call_cannot_take_from_escrow() {
        world();
        let t = fx::mint(b"a", A, 0);
        exchange::list(&sig(A), t, APT, 0, 100);
        object::transfer_call(&sig(A), object::object_address(&t), A);
    }

    #[test]
    #[expected_failure]
    fun ep_seller_cannot_spend_the_bid() {
        world();
        let t = fx::mint(b"a", A, 0);
        auction::create(&sig(A), t, APT, 1, 0, 4600, 0, 0, 100);
        let e = object::owner(t);
        auction::bid(&sig(B), e, 7 * APT);
        aptos_framework::fungible_asset::transfer(&sig(A), primary_fungible_store::primary_store(e, fx::apt()),
            primary_fungible_store::primary_store(A, fx::apt()), 1);
    }

    #[test]
    // Puntata vicina a u64::MAX: il minimo dopo supera u64. Nessun overflow, l'asta si chiude, i conti tornano.
    fun ep_minimum_beyond_u64() {
        fx::start();
        let big = 10000000000000000000;
        fx::fund(B, big); fx::fund(C, 8000000000000000000);
        let t = fx::mint(b"a", A, 1000);
        auction::create(&sig(A), t, big, big, 0, 4600, 0, 0, 100);
        let e = object::owner(t);
        auction::bid(&sig(B), e, big);
        assert!(auction::min_bid(e) == 20000000000000000000, 1);
        auction::bid_up_to(&sig(C), e, 1, MAX);
        let (n, why, _) = auction::missed_events();
        assert!(n == 1 && why == 1 && bal(C) == 8000000000000000000, 2);
        fx::at(4600);
        auction::settle(e);
        assert!(bal(A) == big - big / 8 - big / 100 && object::owner(t) == B, 3);
    }

    #[test]
    // Chi punta è un oggetto che poi viene cancellato: il rimborso arriva al suo indirizzo e l'asta non si blocca.
    fun ep_deleted_object_bidder_does_not_block() {
        world();
        let t = fx::mint(b"a", A, 0);
        auction::create(&sig(A), t, APT, 1, 0, 4600, 0, 0, 100);
        let e = object::owner(t);
        let cref = object::create_object(X);
        let os = object::generate_signer(&cref);
        let o = signer::address_of(&os);
        fx::fund(o, 3 * APT);
        auction::bid(&os, e, 3 * APT);
        object::delete(object::generate_delete_ref(&cref));
        auction::bid(&sig(C), e, 4 * APT);
        assert!(bal(o) == 3 * APT, 1);
        fx::at(4600);
        auction::settle(e);
        assert!(object::owner(t) == C, 2);
    }

    #[test]
    // BASSO (EP-C1): il contratto lascia vendere il diritto anche con royalty del creatore a 0: chi compra paga per nulla.
    fun ep_zero_percent_right_can_be_sold() {
        world();
        let t = fx::mint(b"a", A, 0);
        studio::list_right(&sig(A), utf8(b"a"), 100 * APT);
        studio::buy_right(&sig(B), utf8(b"a"), 100 * APT);
        exchange::list(&sig(A), t, 100 * APT, 0, 100);
        exchange::buy(&sig(C), object::owner(t), 100 * APT);
        let (to_holder, _) = studio::royalty_due(utf8(b"a"));
        assert!(to_holder == 0, 1);
    }

    #[test]
    // BASSO (EP-C2): bid_up_to ripetuta da chi è GIÀ in testa rilancia contro sé stessi.
    fun ep_bid_up_to_twice_raises_yourself() {
        world();
        let t = fx::mint(b"a", A, 0);
        auction::create(&sig(A), t, 10 * APT, 10 * APT, 0, 4600, 0, 0, 100);
        let e = object::owner(t);
        auction::bid_up_to(&sig(B), e, 10 * APT, 30 * APT);
        auction::bid_up_to(&sig(B), e, 10 * APT, 30 * APT);
        let (who, amount) = auction::top_bid(e);
        assert!(who == B && amount == 20 * APT && bal(B) == 980 * APT, 1);
    }
}
