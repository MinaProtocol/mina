(** Ordering of the commands that the replayer applies.

    The archive database gives three lists of commands: internal commands, user
    commands and zkApp commands. Each list is sorted by global slot since
    genesis and then by sequence number. The replayer must apply the commands
    of the three lists as one stream, in the same order as the block producer
    did. This module has the pure logic for that. It does not use the
    database. *)

(** The key that the replayer sorts by: global slot since genesis, then
    sequence number. *)
type key = int64 * int

(** The result of [next]. Each constructor holds the chosen command and the
    rest of the list that the command came from. *)
type ('ic, 'uc, 'zc) next =
  | Done  (** all three lists are empty *)
  | Internal of 'ic * 'ic list
  | User of 'uc * 'uc list
  | Zkapp of 'zc * 'zc list

(** Choose the command with the smallest key among the heads of the three
    lists. If two or more heads have the same key, the order of preference is:
    internal command, user command, zkApp command. *)
val next :
     internal_key:('ic -> key)
  -> user_key:('uc -> key)
  -> zkapp_key:('zc -> key)
  -> 'ic list
  -> 'uc list
  -> 'zc list
  -> ('ic, 'uc, 'zc) next

(** Comparison function to sort internal commands. [key] gives the global
    slot since genesis, the sequence number and the secondary sequence number.
    [typ] gives the command type. If the keys are equal, a coinbase is before a
    fee transfer via coinbase. Any other pair with equal keys is an error, and
    the function raises [Failure]. *)
val compare_internal :
  key:('ic -> int64 * int * int) -> typ:('ic -> string) -> 'ic -> 'ic -> int
