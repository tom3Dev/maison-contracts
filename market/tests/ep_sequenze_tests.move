// Esame prima del pubblico (27 dic): sequenze CASUALI con seme contro un MODELLO indipendente dei conti.
// Dopo OGNI passo: saldi reali = modello (utenti, Casa, cassetti), ogni deposito ha esattamente la puntata o
// l'offerta dovuta, ogni opera è di chi deve essere, la somma di tutto è costante.
// In fondo a ogni sequenza: mercato e studio IN PAUSA, tempo avanti, un estraneo chiude tutto: nessuno resta bloccato.
#[test_only]
module maison_market::ep_sequenze_tests {
    use std::option;
    use std::signer;
    use std::string::{String, utf8};
    use aptos_std::ed25519;
    use aptos_framework::object::{Self, Object, ObjectCore};
    use aptos_token_objects::token::Token;
    use maison::studio;
    use maison_market::auction;
    use maison_market::exchange;
    use maison_market::fixtures::{Self as fx, sig, bal};
    use maison_market::house;
    use maison_market::live;

    const CANVAS: vector<u8> = x"0178da1d8b4b0ac0200c05af12720093fe36455df42a22add01f2ac6debeb5f0606098a75359a11efb990c6e39df3391882819d41557ea9999be02a1042fcb550d3230746d68b50bd1ed1edca72704f7fc88064724abdbcfbe93981bde";
    const CANVAS_HASH: vector<u8> = x"8eb0314ecf609db2ffbc79b2a046c287d00c12b68abda825555f71802e1ad1f1";
    const EMPTY_HASH: vector<u8> = x"a7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a";
    const NU: u64 = 5;                       // utenti
    const NT: u64 = 4;                       // opere
    const FUND: u64 = 1000000000000;         // 10.000 APT a testa
    const NEVER: u64 = 18446744073709551615;
    const FEE: address = @0xFEE;
    const STRANGER: address = @0x9999;

    const FREE: u8 = 0;
    const LISTED: u8 = 1;
    const AUCTION: u8 = 2;
    const DEAD: u8 = 3;

    struct Art has copy, drop {
        t: Object<Token>, id: String, cbps: u64, place: u8, owner: u64,      // owner = proprietario o venditore
        hidden: bool, edits: u64, holder: u64, right: u64, right_for: u64,   // right 0 = non in vendita; right_for NU = tutti
        drawer: address, arrived: u128, tm: u128, th: u128,
        at: address, price: u64, exp: u64, fee: u64,                         // inserzione o asta
        inc: u64, start: u64, end: u64, ext: u64, max_end: u64, buy_now: u64, bidder: u64, bid: u64,
    }
    struct Off has copy, drop { at: address, art: u64, buyer: u64, amount: u64, exp: u64, edits: u64, open: bool }
    struct World has drop {
        s: u64, now: u64, fee: u64, paused: bool, spaused: bool, arts: vector<Art>, offs: vector<Off>, u: vector<u64>,
        house: u64, maison: u64, closed: vector<address>, sk: ed25519::SecretKey, done: vector<u64>,
    }

    fun rnd(w: &mut World, n: u64): u64 {
        w.s = ((((w.s as u128) * 6364136223846793005 + 1442695040888963407) % 18446744073709551616) as u64);
        (w.s >> 33) % n
    }
    fun ua(i: u64): address { if (i == 0) @0x101 else if (i == 1) @0x102 else if (i == 2) @0x103 else if (i == 3) @0x104 else @0x105 }
    fun us(i: u64): signer { sig(ua(i)) }
    fun ids(i: u64): String { utf8(if (i == 0) b"a0" else if (i == 1) b"a1" else if (i == 2) b"a2" else b"a3") }
    // Prezzi: spesso 1..60 octas (arrotondamenti), a volte grandi.
    fun price(w: &mut World): u64 { if (rnd(w, 2) == 0) 1 + rnd(w, 60) else 1 + rnd(w, 2000000000) }

    fun setup(seed: u64): World {
        let (sk, pk) = ed25519::generate_keys();
        studio::set_signer_key(&sig(@maison), ed25519::validated_public_key_to_bytes(&pk));
        let w = World { s: seed, now: 1000, fee: 100, paused: false, spaused: false, arts: vector[], offs: vector[], u: vector[],
            house: 0, maison: 0, closed: vector[], sk, done: vector[] };
        for (i in 0..NU) { fx::fund(ua(i), FUND); w.u.push_back(FUND); };
        for (i in 0..22) w.done.push_back(0);
        for (i in 0..NT) {
            let o = rnd(&mut w, NU);
            let c = if (rnd(&mut w, 4) == 0) 0 else rnd(&mut w, 1001);
            let id = ids(i);
            let m = studio::mint_message(CANVAS_HASH, 4, ua(o), id, utf8(b""), utf8(b"T"), utf8(b"D"), utf8(b"https://maisonapt.app/m"), true, c, 0, NEVER);
            let g = ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(&w.sk, m));
            studio::mint(&us(o), CANVAS, id, utf8(b""), utf8(b"T"), utf8(b"D"), utf8(b"https://maisonapt.app/m"), true, c, 0, NEVER, g);
            w.arts.push_back(Art { t: object::address_to_object<Token>(*option::borrow(&studio::token_of(id))), id, cbps: c, place: FREE,
                owner: o, hidden: false, edits: 0, holder: o, right: 0, right_for: NU, drawer: studio::drawer_of(id), arrived: 0, tm: 0, th: 0,
                at: @0x0, price: 0, exp: 0, fee: 0, inc: 0, start: 0, end: 0, ext: 0, max_end: 0, buy_now: 0, bidder: 0, bid: 0 });
        };
        w
    }

    // Conto indipendente di una vendita: royalty e commissione per difetto, il resto al venditore.
    fun sale(w: &mut World, k: u64, price: u64, fee_bps: u64) {
        let a = &mut w.arts[k];
        let roy = (((price as u128) * ((250 + a.cbps) as u128) / 10000) as u64);
        let fee = (((price as u128) * (fee_bps as u128) / 10000) as u64);
        a.arrived += (roy as u128);
        let seller = a.owner;
        w.house += fee;
        w.u[seller] = w.u[seller] + price - roy - fee;
    }
    // Conto indipendente di un ritiro dal cassetto.
    fun drain(w: &mut World, k: u64, with_holder: bool) {
        let a = &mut w.arts[k];
        let maison = a.arrived * 250 / ((250 + a.cbps) as u128) - a.tm;
        w.maison += (maison as u64);
        a.tm += maison;
        if (with_holder) {
            let h = a.arrived - a.tm - a.th;
            a.th += h;
            let i = a.holder;
            w.u[i] = w.u[i] + (h as u64);
        };
    }
    fun leave(w: &mut World, k: u64, to: u64) {      // l'opera esce dal deposito
        let at = w.arts[k].at;
        w.closed.push_back(at);
        let a = &mut w.arts[k];
        a.place = FREE; a.owner = to; a.at = @0x0; a.bid = 0;
    }

    fun check(w: &World) {
        let sum = 0u128;
        for (i in 0..NU) { assert!(bal(ua(i)) == w.u[i], 100 + i); sum += (w.u[i] as u128); };
        assert!(bal(FEE) == w.house, 110);
        assert!(bal(@maison) == w.maison, 111);
        sum += (w.house as u128) + (w.maison as u128);
        for (k in 0..NT) {
            let a = &w.arts[k];
            let left = ((a.arrived - a.tm - a.th) as u64);
            assert!(bal(a.drawer) == left, 120);
            sum += (left as u128);
            let ta = object::object_address(&a.t);
            assert!(studio::is_artwork(ta) == (a.place != DEAD), 121);
            if (a.place == FREE) assert!(object::owner(a.t) == ua(a.owner), 122);
            if (a.place == LISTED || a.place == AUCTION) {
                assert!(object::owner(a.t) == a.at, 123);
                assert!(object::owner(object::address_to_object<ObjectCore>(a.at)) == @0x0, 124);
                assert!(house::deliverable(a.at), 125);
                assert!(bal(a.at) == a.bid, 126);
                sum += (a.bid as u128);
            };
            if (a.place == AUCTION) {
                let (_, _, _, _, _, end, _) = auction::auction_info(a.at);
                assert!(end == a.end && end <= a.max_end, 127);
                let (b, n) = auction::top_bid(a.at);
                assert!(n == a.bid && (n == 0 || b == ua(a.bidder)), 128);
                assert!(a.buy_now == 0 || a.bid < a.buy_now, 129);
            };
            let (_, _, _, _, h) = studio::royalty_info(a.id);
            assert!(h == ua(a.holder), 130);
        };
        w.offs.for_each_ref(|o| {
            let o: &Off = o;
            assert!(exchange::is_offer(o.at) == o.open, 140);
            assert!(bal(o.at) == if (o.open) o.amount else 0, 141);
            if (o.open) sum += (o.amount as u128);
        });
        w.closed.for_each_ref(|c| {
            assert!(bal(*c) == 0, 150);
            assert!(!object::is_object(*c) && !auction::is_auction(*c) && !exchange::is_listing(*c), 151);
        });
        assert!(sum == (FUND as u128) * (NU as u128), 160);
    }

    fun enter(w: &mut World, k: u64, who: u64, amount: u64) {    // una puntata entrata: modello
        let old = w.arts[k].bid;
        let ob = w.arts[k].bidder;
        w.u[who] = w.u[who] - amount;
        if (old > 0) w.u[ob] = w.u[ob] + old;
        let now = w.now;
        let a = &mut w.arts[k];
        a.bid = amount; a.bidder = who;
        if (a.end - now <= a.ext) { a.end = if (a.end + a.ext > a.max_end) a.max_end else a.end + a.ext };
    }
    fun bought_now(w: &mut World, k: u64, who: u64) {
        let (p, old, ob, f) = (w.arts[k].buy_now, w.arts[k].bid, w.arts[k].bidder, w.arts[k].fee);
        if (old > 0) w.u[ob] = w.u[ob] + old;
        w.u[who] = w.u[who] - p;
        sale(w, k, p, f);
        leave(w, k, who);
    }
    fun open_model(w: &mut World, k: u64, p: u64, inc: u64, start: u64, dur: u64, ext: u64, extra: u64, bn: u64) {
        let (now, fee) = (w.now, w.fee);
        let a = &mut w.arts[k];
        a.place = AUCTION; a.at = object::owner(a.t); a.price = p; a.inc = inc; a.fee = fee;
        a.start = if (start < now) now else start; a.end = a.start + dur; a.ext = ext; a.max_end = a.end + extra; a.buy_now = bn; a.bid = 0;
    }

    fun step(w: &mut World) {
        let op = rnd(w, 22);
        let k = rnd(w, NT);
        let who = rnd(w, NU);
        let a = w.arts[k];
        // operazioni aderenti allo stato, se no quasi ogni passo sarebbe a vuoto
        if (a.place == FREE && (op == 1 || op == 2 || op == 3)) op = 0;
        if (a.place == FREE && op >= 6 && op <= 12) op = if (op < 9) 4 + op % 2 else 14;
        if (a.place == LISTED && op >= 4 && op <= 12) op = 1 + op % 3;
        if (a.place == AUCTION && op <= 5) op = 6 + op % 4;
        if (a.place == AUCTION && op == 12 && rnd(w, 3) > 0) op = 8;
        if (a.place == AUCTION && a.buy_now > 0 && (op == 11 || op == 0) && w.now < a.end) op = 10;
        let live_auction = a.place == AUCTION && w.now >= a.start && w.now < a.end;
        let sellable = a.place == FREE && !a.hidden && !w.paused;
        let ok = true;
        if (op == 0 && sellable) {
            let p = price(w);
            let exp = if (rnd(w, 2) == 0) 0 else w.now + 1 + rnd(w, 9000);
            exchange::list(&us(a.owner), a.t, p, exp, w.fee);
            let fee = w.fee;
            let m = &mut w.arts[k];
            m.place = LISTED; m.at = object::owner(a.t); m.price = p; m.exp = exp; m.fee = fee; m.bid = 0;
        } else if (op == 1 && a.place == LISTED && !w.paused && who != a.owner && (a.exp == 0 || w.now < a.exp) && w.u[who] >= a.price) {
            exchange::buy(&us(who), a.at, a.price + rnd(w, 5));
            w.u[who] = w.u[who] - a.price;
            sale(w, k, a.price, a.fee);
            leave(w, k, who);
        } else if (op == 2 && a.place == LISTED && !w.paused) {
            let p = price(w);
            exchange::set_price(&us(a.owner), a.at, p, w.fee);
            w.arts[k].price = p; w.arts[k].fee = w.fee;
        } else if (op == 3 && a.place == LISTED && rnd(w, 3) == 0) {
            let by = if (a.exp != 0 && w.now >= a.exp) sig(STRANGER) else us(a.owner);
            exchange::cancel(&by, a.at);
            leave(w, k, a.owner);
        } else if ((op == 4 || op == 5) && sellable) {
            let p = price(w);
            let inc = 1 + rnd(w, p);
            let start = if (rnd(w, 3) == 0) w.now + rnd(w, 5000) else rnd(w, 900);
            let dur = if (op == 4) 3600 + rnd(w, 90000) else 30 + rnd(w, 86371);
            let ext = if (rnd(w, 3) == 0) 0 else 1 + rnd(w, if (dur < 3600) dur else 3600);
            let extra = if (ext == 0) 0 else if (rnd(w, 2) == 0) ext + rnd(w, 3) else ext + rnd(w, 86400 - ext + 1);
            let bn = if (op == 5 && rnd(w, 2) == 0) p + 1 + rnd(w, 2 * p) else 0;
            if (op == 4) {
                let s = if (start < w.now) w.now else start;
                auction::create(&us(a.owner), a.t, p, inc, start, s + dur, ext, extra, w.fee)
            } else live::create(&us(a.owner), a.t, p, inc, start, dur, ext, extra, bn, w.fee);
            open_model(w, k, p, inc, start, dur, ext, extra, bn);
        } else if ((op == 6 || op == 7) && live_auction && who != a.owner) {
            let need = if (a.bid == 0) a.price else a.bid + a.inc;
            let span = if (rnd(w, 2) == 0) 1 else 1 + a.inc * 3;
            let amount = need + rnd(w, span);
            if (w.u[who] < amount) return;
            auction::bid(&us(who), a.at, amount);
            if (a.buy_now > 0 && amount >= a.buy_now) bought_now(w, k, who) else enter(w, k, who, amount);
        } else if ((op == 8 || op == 9) && a.place == AUCTION && w.now >= a.start && who != a.owner) {
            // qualunque cifra e massimo, anche a gara finita: o entra come da regola, o non si muove niente
            let need = if (a.bid == 0) a.price else a.bid + a.inc;
            let amount = 1 + rnd(w, 2 * need);
            let max = amount + rnd(w, 2 * need);
            if (w.u[who] < max) return;
            auction::bid_up_to(&us(who), a.at, amount, max);
            let place = if (amount > need) amount else need;
            if (w.now < a.end) {
                if (a.buy_now > 0 && place >= a.buy_now && max >= a.buy_now) bought_now(w, k, who)
                else if (place <= max) enter(w, k, who, place);
            };
        } else if (op == 10 && live_auction && a.buy_now > 0 && who != a.owner && w.u[who] >= a.buy_now) {
            live::buy_now(&us(who), a.at, a.buy_now);
            bought_now(w, k, who);
        } else if (op == 11 && a.place == AUCTION && w.now >= a.end) {
            auction::settle(a.at);
            if (a.bid == 0) leave(w, k, a.owner) else { sale(w, k, a.bid, a.fee); leave(w, k, a.bidder) };
        } else if (op == 12 && a.place == AUCTION && a.bid == 0) {
            auction::cancel(&us(a.owner), a.at);
            leave(w, k, a.owner);
        } else if (op == 13 && a.place != DEAD && !a.hidden && !w.paused) {
            let p = price(w);
            if (w.u[who] < p) return;
            let exp = w.now + 1 + rnd(w, 20000);
            exchange::make_offer(&us(who), a.t, p, exp);
            w.u[who] = w.u[who] - p;
            w.offs.push_back(Off { at: exchange::last_offer(), art: k, buyer: who, amount: p, exp, edits: a.edits, open: true });
        } else if ((op == 14 || op == 15) && w.offs.length() > 0) {
            let n = w.offs.length();
            let j = rnd(w, n);
            if (op == 14) {      // cerca la prima accettabile, partendo da un punto a caso
                for (z in 0..n) {
                    let o = w.offs[(j + z) % n];
                    let b = w.arts[o.art];
                    if (o.open && b.place == FREE && !b.hidden && w.now < o.exp && b.owner != o.buyer && b.edits == o.edits) {
                        j = (j + z) % n;
                        break
                    };
                };
            };
            let o = w.offs[j];
            let b = w.arts[o.art];
            if (!o.open) return;
            if (op == 14 && b.place == FREE && !b.hidden && !w.paused && w.now < o.exp && b.owner != o.buyer && b.edits == o.edits) {
                exchange::accept_offer(&us(b.owner), o.at, 0);
                let f = w.fee;
                sale(w, o.art, o.amount, f);
                w.arts[o.art].owner = o.buyer;
            } else if (op == 15) {
                exchange::cancel_offer(&if (w.now >= o.exp) sig(STRANGER) else us(o.buyer), o.at);
                w.u[o.buyer] = w.u[o.buyer] + o.amount;
            } else return;
            w.offs[j].open = false;
        } else if (op == 16 && a.place == FREE && !a.hidden) {
            if (rnd(w, 2) == 0) object::transfer(&us(a.owner), a.t, ua(who))
            else object::transfer_call(&us(a.owner), object::object_address(&a.t), ua(who));
            w.arts[k].owner = who;
        } else if (op == 17 && a.place == FREE) {
            // lapide del framework, modifica, eliminazione vera
            let r = rnd(w, 8);
            if (a.hidden || r == 0) {
                if (a.hidden) object::unburn(&us(a.owner), a.t) else object::burn(&us(a.owner), a.t);
                w.arts[k].hidden = !a.hidden;
            } else if (r < 6 && !w.spaused) {
                let ta = object::object_address(&a.t);
                let m = studio::edit_message(EMPTY_HASH, 4, ua(a.owner), ta, a.edits, utf8(b"N"), utf8(b"D"), utf8(b"https://maisonapt.app/n"), 0, NEVER);
                let g = ed25519::signature_to_bytes(&ed25519::sign_arbitrary_bytes(&w.sk, m));
                studio::edit(&us(a.owner), vector[], ta, utf8(b"N"), utf8(b"D"), utf8(b"https://maisonapt.app/n"), 0, NEVER, g);
                w.arts[k].edits = a.edits + 1;
            } else if (r == 7 && k != 0 && rnd(w, 3) == 0 && (a.cbps == 0 || a.holder == a.owner)) {
                studio::burn(&us(a.owner), object::object_address(&a.t));
                w.arts[k].place = DEAD; w.arts[k].right = 0;
            } else return;
        } else if (op == 18) {
            let r = rnd(w, 4);
            if (w.paused || (r == 0 && rnd(w, 3) == 0)) { let p = !w.paused; house::set_paused(&sig(@maison_market), p); w.paused = p }
            else if (w.spaused || (r == 1 && rnd(w, 3) == 0)) { let p = !w.spaused; studio::set_paused(&sig(@maison), p); w.spaused = p }
            else { let f = rnd(w, 501); house::set_fee(&sig(@maison_market), f); w.fee = f };
        } else if (op == 19) {
            let r = rnd(w, 5);
            // a volte esattamente sul secondo della fine di un'asta, o un secondo prima
            w.now = if (r < 2 && a.place == AUCTION && a.end - 1 > w.now) a.end - r
                    else w.now + 1 + rnd(w, if (r == 4) 200000 else 3000);
            fx::at(w.now);
        } else if (op == 20) {
            let due = a.arrived * 250 / ((250 + a.cbps) as u128) - a.tm;
            if (rnd(w, 2) == 0) {
                if (due == 0) return;
                studio::withdraw_maison_royalties(&sig(@maison), a.id);
                drain(w, k, false);
            } else {
                if (a.arrived == a.tm + a.th) return;
                studio::withdraw_royalties(&us(a.holder), a.id, fx::apt());
                drain(w, k, true);
            };
        } else if (op == 21 && a.place != DEAD) {
            if (a.right > 0 && who != a.holder && (a.right_for == NU || a.right_for == who) && w.u[who] >= a.right) {
                studio::buy_right(&us(who), a.id, a.right);
                drain(w, k, true);
                let f = a.right / 100;
                w.u[who] = w.u[who] - a.right;
                w.maison += f;
                w.u[a.holder] = w.u[a.holder] + a.right - f;
                w.arts[k].holder = who; w.arts[k].right = 0; w.arts[k].right_for = NU;
            } else if (who == a.holder) {
                let p = 10000000 + rnd(w, 99999999);
                studio::list_right(&us(who), a.id, p);
                w.arts[k].right = p; w.arts[k].right_for = NU;
            } else {
                let p = 10000000 + rnd(w, 99999999);
                studio::list_right_to(&us(a.holder), a.id, p, ua(who));
                w.arts[k].right = p; w.arts[k].right_for = who;
            };
        } else ok = false;
        if (ok) w.done[op] = w.done[op] + 1;
    }

    // Tutto in pausa, tempo avanti: un estraneo (o il venditore, dove serve) svuota ogni deposito.
    fun close_all(w: &mut World) {
        if (!w.paused) house::set_paused(&sig(@maison_market), true);
        if (!w.spaused) studio::set_paused(&sig(@maison), true);
        w.now = w.now + 40 * 86400;
        fx::at(w.now);
        for (k in 0..NT) {
            let a = w.arts[k];
            if (a.place == LISTED) {
                exchange::cancel(&if (a.exp != 0) sig(STRANGER) else us(a.owner), a.at);
                leave(w, k, a.owner);
            } else if (a.place == AUCTION) {
                auction::settle(a.at);
                if (a.bid == 0) leave(w, k, a.owner) else { sale(w, k, a.bid, a.fee); leave(w, k, a.bidder) };
            };
        };
        for (j in 0..w.offs.length()) {
            let o = w.offs[j];
            if (o.open) {
                exchange::cancel_offer(&sig(STRANGER), o.at);
                w.u[o.buyer] = w.u[o.buyer] + o.amount;
                w.offs[j].open = false;
            };
        };
        for (k in 0..NT) {
            let a = w.arts[k];
            if (a.arrived > a.tm + a.th) { studio::withdraw_royalties(&us(a.holder), a.id, fx::apt()); drain(w, k, true) };
            assert!(bal(a.drawer) == 0, 200);
        };
        check(w);
        house::set_paused(&sig(@maison_market), false);
        studio::set_paused(&sig(@maison), false);
    }

    // Una sequenza in un mondo nuovo.
    fun run(seed: u64, steps: u64): World {
        fx::start_with_fee(100);
        let w = setup(seed);
        check(&w);
        for (i in 0..steps) { step(&mut w); check(&w); };
        close_all(&mut w);
        w
    }

    #[test]
    // Il generatore deve davvero toccare TUTTE le 22 operazioni, se no le prove sotto non dicono niente.
    fun ep_copertura() {
        let w = run(11, 900);
        for (i in 0..22) assert!(w.done[i] >= 2, 300 + i);
        assert!(signer::address_of(&us(0)) == @0x101, 0);
    }

    // --- semi generati ---
    #[test] fun s0() { run(1 * 7919, 150); }
    #[test] fun s1() { run(2 * 7919, 150); }
    #[test] fun s2() { run(3 * 7919, 150); }
    #[test] fun s3() { run(4 * 7919, 150); }
    #[test] fun s4() { run(5 * 7919, 150); }
    #[test] fun s5() { run(6 * 7919, 150); }
    #[test] fun s6() { run(7 * 7919, 150); }
    #[test] fun s7() { run(8 * 7919, 150); }
    #[test] fun s8() { run(9 * 7919, 150); }
    #[test] fun s9() { run(10 * 7919, 150); }
    #[test] fun s10() { run(11 * 7919, 150); }
    #[test] fun s11() { run(12 * 7919, 150); }
    #[test] fun s12() { run(13 * 7919, 150); }
    #[test] fun s13() { run(14 * 7919, 150); }
    #[test] fun s14() { run(15 * 7919, 150); }
    #[test] fun s15() { run(16 * 7919, 150); }
    #[test] fun s16() { run(17 * 7919, 150); }
    #[test] fun s17() { run(18 * 7919, 150); }
    #[test] fun s18() { run(19 * 7919, 150); }
    #[test] fun s19() { run(20 * 7919, 150); }
    #[test] fun s20() { run(21 * 7919, 150); }
    #[test] fun s21() { run(22 * 7919, 150); }
    #[test] fun s22() { run(23 * 7919, 150); }
    #[test] fun s23() { run(24 * 7919, 150); }
    #[test] fun s24() { run(25 * 7919, 150); }
    #[test] fun s25() { run(26 * 7919, 150); }
    #[test] fun s26() { run(27 * 7919, 150); }
    #[test] fun s27() { run(28 * 7919, 150); }
    #[test] fun s28() { run(29 * 7919, 150); }
    #[test] fun s29() { run(30 * 7919, 150); }
    #[test] fun s30() { run(31 * 7919, 150); }
    #[test] fun s31() { run(32 * 7919, 150); }
    #[test] fun s32() { run(33 * 7919, 150); }
    #[test] fun s33() { run(34 * 7919, 150); }
    #[test] fun s34() { run(35 * 7919, 150); }
    #[test] fun s35() { run(36 * 7919, 150); }
    #[test] fun s36() { run(37 * 7919, 150); }
    #[test] fun s37() { run(38 * 7919, 150); }
    #[test] fun s38() { run(39 * 7919, 150); }
    #[test] fun s39() { run(40 * 7919, 150); }
    #[test] fun s40() { run(41 * 7919, 150); }
    #[test] fun s41() { run(42 * 7919, 150); }
    #[test] fun s42() { run(43 * 7919, 150); }
    #[test] fun s43() { run(44 * 7919, 150); }
    #[test] fun s44() { run(45 * 7919, 150); }
    #[test] fun s45() { run(46 * 7919, 150); }
    #[test] fun s46() { run(47 * 7919, 150); }
    #[test] fun s47() { run(48 * 7919, 150); }
    #[test] fun s48() { run(49 * 7919, 150); }
    #[test] fun s49() { run(50 * 7919, 150); }
    #[test] fun s50() { run(51 * 7919, 150); }
    #[test] fun s51() { run(52 * 7919, 150); }
    #[test] fun s52() { run(53 * 7919, 150); }
    #[test] fun s53() { run(54 * 7919, 150); }
    #[test] fun s54() { run(55 * 7919, 150); }
    #[test] fun s55() { run(56 * 7919, 150); }
    #[test] fun s56() { run(57 * 7919, 150); }
    #[test] fun s57() { run(58 * 7919, 150); }
    #[test] fun s58() { run(59 * 7919, 150); }
    #[test] fun s59() { run(60 * 7919, 150); }
    #[test] fun s60() { run(61 * 7919, 150); }
    #[test] fun s61() { run(62 * 7919, 150); }
    #[test] fun s62() { run(63 * 7919, 150); }
    #[test] fun s63() { run(64 * 7919, 150); }
    #[test] fun s64() { run(65 * 7919, 150); }
    #[test] fun s65() { run(66 * 7919, 150); }
    #[test] fun s66() { run(67 * 7919, 150); }
    #[test] fun s67() { run(68 * 7919, 150); }
    #[test] fun s68() { run(69 * 7919, 150); }
    #[test] fun s69() { run(70 * 7919, 150); }
    #[test] fun s70() { run(71 * 7919, 150); }
    #[test] fun s71() { run(72 * 7919, 150); }
    #[test] fun s72() { run(73 * 7919, 150); }
    #[test] fun s73() { run(74 * 7919, 150); }
    #[test] fun s74() { run(75 * 7919, 150); }
    #[test] fun s75() { run(76 * 7919, 150); }
    #[test] fun s76() { run(77 * 7919, 150); }
    #[test] fun s77() { run(78 * 7919, 150); }
    #[test] fun s78() { run(79 * 7919, 150); }
    #[test] fun s79() { run(80 * 7919, 150); }
    #[test] fun s80() { run(81 * 7919, 150); }
    #[test] fun s81() { run(82 * 7919, 150); }
    #[test] fun s82() { run(83 * 7919, 150); }
    #[test] fun s83() { run(84 * 7919, 150); }
    #[test] fun s84() { run(85 * 7919, 150); }
    #[test] fun s85() { run(86 * 7919, 150); }
    #[test] fun s86() { run(87 * 7919, 150); }
    #[test] fun s87() { run(88 * 7919, 150); }
    #[test] fun s88() { run(89 * 7919, 150); }
    #[test] fun s89() { run(90 * 7919, 150); }
    #[test] fun s90() { run(91 * 7919, 150); }
    #[test] fun s91() { run(92 * 7919, 150); }
    #[test] fun s92() { run(93 * 7919, 150); }
    #[test] fun s93() { run(94 * 7919, 150); }
    #[test] fun s94() { run(95 * 7919, 150); }
    #[test] fun s95() { run(96 * 7919, 150); }
    #[test] fun s96() { run(97 * 7919, 150); }
    #[test] fun s97() { run(98 * 7919, 150); }
    #[test] fun s98() { run(99 * 7919, 150); }
    #[test] fun s99() { run(100 * 7919, 150); }
    #[test] fun s100() { run(101 * 7919, 150); }
    #[test] fun s101() { run(102 * 7919, 150); }
    #[test] fun s102() { run(103 * 7919, 150); }
    #[test] fun s103() { run(104 * 7919, 150); }
    #[test] fun s104() { run(105 * 7919, 150); }
    #[test] fun s105() { run(106 * 7919, 150); }
    #[test] fun s106() { run(107 * 7919, 150); }
    #[test] fun s107() { run(108 * 7919, 150); }
    #[test] fun s108() { run(109 * 7919, 150); }
    #[test] fun s109() { run(110 * 7919, 150); }
    #[test] fun s110() { run(111 * 7919, 150); }
    #[test] fun s111() { run(112 * 7919, 150); }
    #[test] fun s112() { run(113 * 7919, 150); }
    #[test] fun s113() { run(114 * 7919, 150); }
    #[test] fun s114() { run(115 * 7919, 150); }
    #[test] fun s115() { run(116 * 7919, 150); }
    #[test] fun s116() { run(117 * 7919, 150); }
    #[test] fun s117() { run(118 * 7919, 150); }
    #[test] fun s118() { run(119 * 7919, 150); }
    #[test] fun s119() { run(120 * 7919, 150); }
    #[test] fun s120() { run(121 * 7919, 150); }
    #[test] fun s121() { run(122 * 7919, 150); }
    #[test] fun s122() { run(123 * 7919, 150); }
    #[test] fun s123() { run(124 * 7919, 150); }
    #[test] fun s124() { run(125 * 7919, 150); }
    #[test] fun s125() { run(126 * 7919, 150); }
    #[test] fun s126() { run(127 * 7919, 150); }
    #[test] fun s127() { run(128 * 7919, 150); }
    #[test] fun s128() { run(129 * 7919, 150); }
    #[test] fun s129() { run(130 * 7919, 150); }
    #[test] fun s130() { run(131 * 7919, 150); }
    #[test] fun s131() { run(132 * 7919, 150); }
    #[test] fun s132() { run(133 * 7919, 150); }
    #[test] fun s133() { run(134 * 7919, 150); }
    #[test] fun s134() { run(135 * 7919, 150); }
    #[test] fun s135() { run(136 * 7919, 150); }
    #[test] fun s136() { run(137 * 7919, 150); }
    #[test] fun s137() { run(138 * 7919, 150); }
    #[test] fun s138() { run(139 * 7919, 150); }
    #[test] fun s139() { run(140 * 7919, 150); }
    #[test] fun s140() { run(141 * 7919, 150); }
    #[test] fun s141() { run(142 * 7919, 150); }
    #[test] fun s142() { run(143 * 7919, 150); }
    #[test] fun s143() { run(144 * 7919, 150); }
    #[test] fun s144() { run(145 * 7919, 150); }
    #[test] fun s145() { run(146 * 7919, 150); }
    #[test] fun s146() { run(147 * 7919, 150); }
    #[test] fun s147() { run(148 * 7919, 150); }
    #[test] fun s148() { run(149 * 7919, 150); }
    #[test] fun s149() { run(150 * 7919, 150); }
    #[test] fun s150() { run(151 * 7919, 150); }
    #[test] fun s151() { run(152 * 7919, 150); }
    #[test] fun s152() { run(153 * 7919, 150); }
    #[test] fun s153() { run(154 * 7919, 150); }
    #[test] fun s154() { run(155 * 7919, 150); }
    #[test] fun s155() { run(156 * 7919, 150); }
    #[test] fun s156() { run(157 * 7919, 150); }
    #[test] fun s157() { run(158 * 7919, 150); }
    #[test] fun s158() { run(159 * 7919, 150); }
    #[test] fun s159() { run(160 * 7919, 150); }
    #[test] fun s160() { run(161 * 7919, 150); }
    #[test] fun s161() { run(162 * 7919, 150); }
    #[test] fun s162() { run(163 * 7919, 150); }
    #[test] fun s163() { run(164 * 7919, 150); }
    #[test] fun s164() { run(165 * 7919, 150); }
    #[test] fun s165() { run(166 * 7919, 150); }
    #[test] fun s166() { run(167 * 7919, 150); }
    #[test] fun s167() { run(168 * 7919, 150); }
    #[test] fun s168() { run(169 * 7919, 150); }
    #[test] fun s169() { run(170 * 7919, 150); }
    #[test] fun s170() { run(171 * 7919, 150); }
    #[test] fun s171() { run(172 * 7919, 150); }
    #[test] fun s172() { run(173 * 7919, 150); }
    #[test] fun s173() { run(174 * 7919, 150); }
    #[test] fun s174() { run(175 * 7919, 150); }
    #[test] fun s175() { run(176 * 7919, 150); }
    #[test] fun s176() { run(177 * 7919, 150); }
    #[test] fun s177() { run(178 * 7919, 150); }
    #[test] fun s178() { run(179 * 7919, 150); }
    #[test] fun s179() { run(180 * 7919, 150); }
    #[test] fun s180() { run(181 * 7919, 150); }
    #[test] fun s181() { run(182 * 7919, 150); }
    #[test] fun s182() { run(183 * 7919, 150); }
    #[test] fun s183() { run(184 * 7919, 150); }
    #[test] fun s184() { run(185 * 7919, 150); }
    #[test] fun s185() { run(186 * 7919, 150); }
    #[test] fun s186() { run(187 * 7919, 150); }
    #[test] fun s187() { run(188 * 7919, 150); }
    #[test] fun s188() { run(189 * 7919, 150); }
    #[test] fun s189() { run(190 * 7919, 150); }
    #[test] fun s190() { run(191 * 7919, 150); }
    #[test] fun s191() { run(192 * 7919, 150); }
    #[test] fun s192() { run(193 * 7919, 150); }
    #[test] fun s193() { run(194 * 7919, 150); }
    #[test] fun s194() { run(195 * 7919, 150); }
    #[test] fun s195() { run(196 * 7919, 150); }
    #[test] fun s196() { run(197 * 7919, 150); }
    #[test] fun s197() { run(198 * 7919, 150); }
    #[test] fun s198() { run(199 * 7919, 150); }
    #[test] fun s199() { run(200 * 7919, 150); }
}
