module type S = sig
  module Key : Merkle_ledger.Intf.Key

  module Token_id : Merkle_ledger.Intf.Token_id

  module Account_id :
    Merkle_ledger.Intf.Account_id
      with type key := Key.t
       and type token_id := Token_id.t

  module Hashed_account_id :
    Merkle_ledger.Intf.Hashed_account_id
      with type key := Key.t
       and type token_id := Token_id.t
       and type account_id := Account_id.t

  module Balance : Merkle_ledger.Intf.Balance

  module Account :
    Merkle_ledger.Intf.Account
      with type token_id := Token_id.t
       and type account_id := Account_id.t
       and type hashed_account_id := Hashed_account_id.t
       and type balance := Balance.t

  module Hash : Merkle_ledger.Intf.Hash with type account := Account.t

  module Location : Merkle_ledger.Location_intf.S

  module Location_binable : sig
    include Core_kernel.Hashable.S_binable with type t := Location.t

    include Core_kernel.Comparable.S_binable with type t := Location.t
  end

  module Mask_maps :
    Mask_maps_intf.S
      with type account := Account.t
       and type account_id := Account_id.t
       and type 'a hashed_account_id_map := 'a Hashed_account_id.Map.t
       and type hashed_account_id_set := Hashed_account_id.Set.t
       and type 'a address_map := 'a Location.Addr.Map.t
       and type hash := Hash.t
       and type location := Location.t
       and type 'a location_map := 'a Location.Map.t
       and type 'a token_id_map := 'a Token_id.Map.t

  module Base :
    Base_merkle_tree_intf.S
      with module Addr = Location.Addr
       and module Location = Location
       and type account := Account.t
       and type root_hash := Hash.t
       and type hash := Hash.t
       and type key := Key.t
       and type token_id := Token_id.t
       and type token_id_set := Token_id.Set.t
       and type account_id := Account_id.t
       and type account_id_set := Account_id.Set.t
       and type hashed_account_id := Hashed_account_id.t
end
