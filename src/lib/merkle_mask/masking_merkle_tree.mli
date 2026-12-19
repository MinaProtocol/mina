module Make (I : Inputs_intf.S) :
  Masking_merkle_tree_intf.S
    with module Location = I.Location
     and type parent := I.Base.t
     and type key := I.Key.t
     and type token_id := I.Token_id.t
     and type token_id_set := I.Token_id.Set.t
     and type hash := I.Hash.t
     and type account := I.Account.t
     and type account_id := I.Account_id.t
     and type account_id_set := I.Account_id.Set.t
     and type hashed_account_id := I.Hashed_account_id.t
     and type location := I.Location.t
     and type maps_t := I.Mask_maps.t
