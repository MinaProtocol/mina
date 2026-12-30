module Make_base (Inputs : Intf.Inputs.Intf) :
  Intf.Ledger.ANY
    with module Location = Inputs.Location
    with type key := Inputs.Key.t
     and type token_id := Inputs.Token_id.t
     and type token_id_set := Inputs.Token_id.Set.t
     and type account_id := Inputs.Account_id.t
     and type hash := Inputs.Hash.t
     and type account_id_set := Inputs.Account_id.Set.t
     and type hashed_account_id := Inputs.Hashed_account_id.t
     and type account := Inputs.Account.t
