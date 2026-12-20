/// Maison.apt, mercato: SCAMBIO. Vendita a prezzo fisso e offerte, in APT.
///
/// Inserzioni: il venditore mette il token in un deposito (house::open_escrow) con un prezzo;
/// chi compra paga e riceve il token nella stessa transazione; il venditore può cambiare prezzo
/// o annullare. Un'inserzione può avere una scadenza: dopo, non si compra più e chiunque può
/// farla chiudere (il token torna al venditore).
///
/// Offerte: chi vuole un token deposita gli APT in un oggetto dell'offerta, con una scadenza.
/// Il proprietario del token accetta (token a chi offre, APT al venditore meno royalty e
/// commissione); chi ha offerto può ritirare quando vuole; dopo la scadenza chiunque può far
/// tornare gli APT a chi li ha offerti.
module maison_market::exchange {
    use std::signer;
    use aptos_framework::aptos_account;
    use aptos_framework::event;
    use aptos_framework::object::{Self, DeleteRef, ExtendRef, Object};
    use aptos_framework::timestamp;
    use aptos_token_objects::token::Token;
    use maison::studio;
    use maison_market::house;

    /// Prezzo o offerta a zero.
    const E_ZERO_PRICE: u64 = 1;
    /// Inserzione inesistente (o già chiusa).
    const E_NO_LISTING: u64 = 2;
    /// Solo il venditore.
    const E_NOT_SELLER: u64 = 3;
    /// Il prezzo supera il massimo che il compratore ha accettato.
    const E_PRICE_CHANGED: u64 = 4;
    /// Inserzione o offerta scaduta.
    const E_EXPIRED: u64 = 5;
    /// Scadenza nel passato.
    const E_BAD_EXPIRY: u64 = 6;
    /// Non si compra da sé stessi.
    const E_SELF: u64 = 7;
    // (8 non usato)
    /// Offerta inesistente (o già chiusa).
    const E_NO_OFFER: u64 = 9;
    /// Solo chi ha fatto l'offerta (prima della scadenza).
    const E_NOT_BUYER: u64 = 10;
    /// Solo il proprietario diretto del token.
    const E_NOT_OWNER: u64 = 11;
    /// Al venditore arriverebbe meno del minimo che ha chiesto.
    const E_PROCEEDS_TOO_LOW: u64 = 12;
    /// L'opera è stata modificata dopo l'offerta: non è più quella per cui si è offerto.
    const E_EDITED: u64 = 13;

    // Dentro l'oggetto-deposito dell'inserzione (token e venditore stanno in house::Escrow).
    #[resource_group_member(group = aptos_framework::object::ObjectGroup)]
    struct Listing has key {
        price: u64,
        expires: u64,                  // 0 = senza scadenza
        fee_bps: u64,                  // commissione della Casa annotata a list e a ogni set_price
    }

    // Dentro l'oggetto dell'offerta, che custodisce gli APT. Proprietario: nessuno
    // (house::nobody), trasferimento spento: solo questo modulo, con `extend`, muove gli APT.
    // Chi offre non può riprenderseli lasciando in piedi un'offerta vuota: deve ritirarla.
    #[resource_group_member(group = aptos_framework::object::ObjectGroup)]
    struct Offer has key {
        buyer: address,
        token: Object<Token>,
        amount: u64,
        expires: u64,
        edits: u64,                    // numero di modifiche dell'opera al momento dell'offerta
        extend: ExtendRef,
        delete: DeleteRef,
    }

    #[event]
    struct Listed has drop, store {
        listing: address, token: address, seller: address, price: u64, expires: u64, fee_bps: u64,
    }

    #[event]
    struct PriceChanged has drop, store { listing: address, price: u64, fee_bps: u64 }

    #[event]
    struct Unlisted has drop, store { listing: address, token: address, seller: address }

    #[event]
    struct Sold has drop, store {
        listing: address, token: address, seller: address, buyer: address, price: u64,
        royalty_payee: address, royalty: u64, fee: u64,
    }

    #[event]
    struct OfferMade has drop, store {
        offer: address, token: address, buyer: address, amount: u64, expires: u64, edits: u64,
    }

    #[event]
    struct OfferCanceled has drop, store { offer: address, token: address, buyer: address, amount: u64 }

    #[event]
    struct OfferAccepted has drop, store {
        offer: address, token: address, seller: address, buyer: address, price: u64,
        royalty_payee: address, royalty: u64, fee: u64,
    }

    // ---------- inserzioni a prezzo fisso ----------

    /// Mette in vendita un token. `expires` = 0 per nessuna scadenza. `max_fee_bps`: la
    /// commissione della Casa che il venditore ha visto; se nel frattempo è stata alzata, la
    /// messa in vendita fallisce. L'indirizzo dell'inserzione (l'oggetto-deposito) è nell'evento Listed.
    public entry fun list(seller: &signer, token: Object<Token>, price: u64, expires: u64, max_fee_bps: u64) {
        assert!(price > 0, E_ZERO_PRICE);
        assert!(expires == 0 || expires > timestamp::now_seconds(), E_BAD_EXPIRY);
        let (escrow, fee_bps) = house::open_escrow(seller, token, max_fee_bps);
        move_to(&escrow, Listing { price, expires, fee_bps });
        event::emit(Listed {
            listing: signer::address_of(&escrow), token: object::object_address(&token),
            seller: signer::address_of(seller), price, expires, fee_bps,
        });
    }

    /// Compra. `max_price` è il massimo che il compratore accetta di pagare (di solito il prezzo
    /// che ha visto): se il venditore l'ha alzato un attimo prima l'acquisto fallisce; se l'ha
    /// abbassato, si paga il prezzo nuovo, più basso.
    public entry fun buy(buyer: &signer, listing: address, max_price: u64) acquires Listing {
        house::assert_not_paused();
        assert!(exists<Listing>(listing), E_NO_LISTING);
        let buyer_addr = signer::address_of(buyer);
        let (token_addr, seller) = house::escrow_info(listing);
        assert!(buyer_addr != seller, E_SELF);
        // Prima si toglie l'inserzione (non può essere comprata due volte), poi si muove il resto.
        let Listing { price, expires, fee_bps } = move_from<Listing>(listing);
        assert!(price <= max_price, E_PRICE_CHANGED);
        assert!(expires == 0 || timestamp::now_seconds() < expires, E_EXPIRED);
        let token = object::address_to_object<Token>(token_addr);
        let (royalty_payee, royalty, fee) = house::pay(buyer, token, seller, price, fee_bps);
        house::close(listing, buyer_addr);
        event::emit(Sold { listing, token: token_addr, seller, buyer: buyer_addr, price, royalty_payee, royalty, fee });
    }

    /// Cambia il prezzo (solo il venditore). L'inserzione prende la commissione della Casa di
    /// ADESSO (con `max_fee_bps` come in `list`): un'inserzione non resta ferma per sempre a una
    /// commissione vecchia, e il venditore vede e accetta quella nuova.
    public entry fun set_price(seller: &signer, listing: address, price: u64, max_fee_bps: u64) acquires Listing {
        house::assert_not_paused();
        assert!(exists<Listing>(listing), E_NO_LISTING);
        let (_, owner) = house::escrow_info(listing);
        assert!(signer::address_of(seller) == owner, E_NOT_SELLER);
        assert!(price > 0, E_ZERO_PRICE);
        let fee_bps = house::fee_within(max_fee_bps);
        let l = borrow_global_mut<Listing>(listing);
        l.price = price;
        l.fee_bps = fee_bps;
        event::emit(PriceChanged { listing, price, fee_bps });
    }

    /// Annulla: il token torna al venditore. Può farlo il venditore quando vuole, chiunque dopo
    /// la scadenza. Funziona anche in pausa.
    public entry fun cancel(caller: &signer, listing: address) acquires Listing {
        assert!(exists<Listing>(listing), E_NO_LISTING);
        let (token, seller) = house::escrow_info(listing);
        let Listing { price: _, expires, fee_bps: _ } = move_from<Listing>(listing);
        assert!(
            signer::address_of(caller) == seller || (expires != 0 && timestamp::now_seconds() >= expires),
            E_NOT_SELLER,
        );
        house::close(listing, seller);
        event::emit(Unlisted { listing, token, seller });
    }

    // ---------- offerte ----------

    /// Offre `amount` APT per un token, fino a `expires`. Gli APT lasciano subito il wallet e
    /// restano nell'oggetto dell'offerta (indirizzo nell'evento OfferMade).
    public entry fun make_offer(buyer: &signer, token: Object<Token>, amount: u64, expires: u64) {
        house::assert_not_paused();
        house::assert_artwork(token);
        assert!(amount > 0, E_ZERO_PRICE);
        assert!(expires > timestamp::now_seconds(), E_BAD_EXPIRY);
        let buyer_addr = signer::address_of(buyer);
        // L'offerta vale per l'opera com'è ADESSO: se il proprietario la modifica (titolo,
        // descrizione, immagine) l'offerta non si può più accettare.
        let (_, _, edits) = studio::artwork_info(object::object_address(&token));
        let cref = object::create_object(house::nobody());
        object::disable_ungated_transfer(&object::generate_transfer_ref(&cref));
        let offer = object::address_from_constructor_ref(&cref);
        move_to(&object::generate_signer(&cref), Offer {
            buyer: buyer_addr, token, amount, expires, edits,
            extend: object::generate_extend_ref(&cref),
            delete: object::generate_delete_ref(&cref),
        });
        aptos_account::transfer(buyer, offer, amount);
        event::emit(OfferMade { offer, token: object::object_address(&token), buyer: buyer_addr, amount, expires, edits });
    }

    /// Ritira l'offerta: gli APT tornano a chi li ha offerti. Chi ha offerto può farlo sempre;
    /// dopo la scadenza può farlo chiunque (gli APT vanno comunque a chi ha offerto).
    /// Funziona anche in pausa.
    public entry fun cancel_offer(caller: &signer, offer: address) acquires Offer {
        assert!(exists<Offer>(offer), E_NO_OFFER);
        let Offer { buyer, token, amount, expires, edits: _, extend, delete } = move_from<Offer>(offer);
        assert!(signer::address_of(caller) == buyer || timestamp::now_seconds() >= expires, E_NOT_BUYER);
        // Rimborso diretto: `buyer` ha firmato l'offerta, quindi è un account vero, e un
        // trasferimento di APT non può essere rifiutato da chi lo riceve.
        aptos_account::transfer(&object::generate_signer_for_extending(&extend), buyer, amount);
        object::delete(delete);
        event::emit(OfferCanceled { offer, token: object::object_address(&token), buyer, amount });
    }

    /// Il proprietario del token accetta l'offerta. `min_proceeds`: il minimo che vuole
    /// incassare dopo royalty e commissione (lo protegge se la commissione cambia un attimo prima).
    public entry fun accept_offer(owner: &signer, offer: address, min_proceeds: u64) acquires Offer {
        house::assert_not_paused();
        assert!(exists<Offer>(offer), E_NO_OFFER);
        let seller = signer::address_of(owner);
        let Offer { buyer, token, amount, expires, edits, extend, delete } = move_from<Offer>(offer);
        assert!(timestamp::now_seconds() < expires, E_EXPIRED);
        assert!(seller != buyer, E_SELF);
        // Proprietario DIRETTO: un token in deposito (in vendita o all'asta) non si può cedere.
        assert!(object::is_owner(token, seller), E_NOT_OWNER);
        house::assert_artwork(token);      // non "nascosta"
        let (_, _, edits_now) = studio::artwork_info(object::object_address(&token));
        assert!(edits_now == edits, E_EDITED);
        object::transfer(owner, token, buyer);
        let vault = object::generate_signer_for_extending(&extend);
        let (royalty_payee, royalty, fee) = house::pay(&vault, token, seller, amount, house::fee_bps());
        assert!(amount - royalty - fee >= min_proceeds, E_PROCEEDS_TOO_LOW);
        object::delete(delete);
        event::emit(OfferAccepted {
            offer, token: object::object_address(&token), seller, buyer, price: amount,
            royalty_payee, royalty, fee,
        });
    }

    #[test_only]
    public fun last_listing(): address {
        let v = event::emitted_events<Listed>();
        v[v.length() - 1].listing
    }

    #[test_only]
    public fun last_offer(): address {
        let v = event::emitted_events<OfferMade>();
        v[v.length() - 1].offer
    }

    // ---------- letture ----------

    #[view]
    /// (token, venditore, prezzo, scadenza) di un'inserzione aperta.
    public fun listing_info(listing: address): (address, address, u64, u64) acquires Listing {
        assert!(exists<Listing>(listing), E_NO_LISTING);
        let (token, seller) = house::escrow_info(listing);
        let l = borrow_global<Listing>(listing);
        (token, seller, l.price, l.expires)
    }

    #[view]
    /// Commissione della Casa annotata nell'inserzione (quella che si pagherà alla vendita).
    public fun listing_fee(listing: address): u64 acquires Listing {
        assert!(exists<Listing>(listing), E_NO_LISTING);
        borrow_global<Listing>(listing).fee_bps
    }

    #[view]
    public fun is_listing(listing: address): bool { exists<Listing>(listing) }

    #[view]
    /// (token, chi offre, APT, scadenza) di un'offerta aperta.
    public fun offer_info(offer: address): (address, address, u64, u64) acquires Offer {
        assert!(exists<Offer>(offer), E_NO_OFFER);
        let o = borrow_global<Offer>(offer);
        (object::object_address(&o.token), o.buyer, o.amount, o.expires)
    }

    #[view]
    public fun is_offer(offer: address): bool { exists<Offer>(offer) }
}
