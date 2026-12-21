/* global kimchi_ffi, caml_string_of_jsstring */

// The wasm and napi backends return the linearization tokens as serde JSON.
// These functions convert that JSON into the js_of_ocaml representation of the
// types in kimchi_types.ml.
//
// js_of_ocaml numbers the constructors of a variant in declaration order,
// separately for constant constructors, which are the integers 0, 1, ..., and
// for constructors with arguments, which are arrays [tag, arg1, arg2, ...]
// with tags 0, 1, .... Each type below lists its constructors in that way, in
// the order kimchi_types.ml declares them.

// Provides: linearization_variant_of_json
var linearization_variant_of_json = function (
  constants,
  non_constants,
  args_of_json,
  json
) {
  if (typeof json === 'string') {
    var index = constants.indexOf(json);
    if (index < 0) {
      throw new Error('linearization: unknown constructor ' + json);
    }
    return index;
  }
  var name = Object.keys(json)[0];
  var tag = non_constants.indexOf(name);
  if (tag < 0) {
    throw new Error('linearization: unknown constructor ' + name);
  }
  return [tag].concat(args_of_json[name](json[name]));
};

// Provides: linearization_constant_of_json
var linearization_constant_of_json = function (constants, json) {
  var index = constants.indexOf(json);
  if (index < 0) {
    throw new Error('linearization: unknown constructor ' + json);
  }
  return index;
};

// Provides: linearization_gate_type_of_json
// Requires: linearization_constant_of_json
var linearization_gate_type_of_json = function (json) {
  return linearization_constant_of_json(
    [
      'Zero',
      'Generic',
      'Poseidon',
      'CompleteAdd',
      'VarBaseMul',
      'EndoMul',
      'EndoMulScalar',
      'Lookup',
      'RangeCheck0',
      'RangeCheck1',
      'ForeignFieldAdd',
      'ForeignFieldMul',
      'Xor16',
      'Rot64',
    ],
    json
  );
};

// Provides: linearization_lookup_pattern_of_json
// Requires: linearization_constant_of_json
var linearization_lookup_pattern_of_json = function (json) {
  return linearization_constant_of_json(
    ['Xor', 'Lookup', 'RangeCheck', 'ForeignFieldMul'],
    json
  );
};

// Provides: linearization_column_of_json
// Requires: linearization_variant_of_json, linearization_lookup_pattern_of_json, linearization_gate_type_of_json
var linearization_column_of_json = function (json) {
  var non_constants = [
    'Witness',
    'LookupSorted',
    'LookupKindIndex',
    'Index',
    'Coefficient',
    'Permutation',
  ];
  var args_of_json = {
    Witness: function (i) {
      return [i];
    },
    LookupSorted: function (i) {
      return [i];
    },
    LookupKindIndex: function (pattern) {
      return [linearization_lookup_pattern_of_json(pattern)];
    },
    Index: function (gate_type) {
      return [linearization_gate_type_of_json(gate_type)];
    },
    Coefficient: function (i) {
      return [i];
    },
    Permutation: function (i) {
      return [i];
    },
  };
  return linearization_variant_of_json(
    [
      'Z',
      'LookupAggreg',
      'LookupTable',
      'LookupRuntimeSelector',
      'LookupRuntimeTable',
    ],
    non_constants,
    args_of_json,
    json
  );
};

// Provides: linearization_feature_flag_of_json
// Requires: linearization_variant_of_json, linearization_lookup_pattern_of_json
var linearization_feature_flag_of_json = function (json) {
  var non_constants = ['LookupPattern', 'TableWidth', 'LookupsPerRow'];
  var args_of_json = {
    LookupPattern: function (pattern) {
      return [linearization_lookup_pattern_of_json(pattern)];
    },
    TableWidth: function (i) {
      return [i];
    },
    LookupsPerRow: function (i) {
      return [i];
    },
  };
  return linearization_variant_of_json(
    [
      'RangeCheck0',
      'RangeCheck1',
      'ForeignFieldAdd',
      'ForeignFieldMul',
      'Xor',
      'Rot',
      'LookupTables',
      'RuntimeLookupTables',
    ],
    non_constants,
    args_of_json,
    json
  );
};

// Provides: linearization_constant_term_of_json
// Requires: linearization_variant_of_json, caml_string_of_jsstring
var linearization_constant_term_of_json = function (json) {
  var non_constants = ['Mds', 'PermutationShift', 'Literal'];
  var args_of_json = {
    Mds: function (row_col) {
      return [row_col[0], row_col[1]];
    },
    PermutationShift: function (i) {
      return [i];
    },
    Literal: function (hex) {
      return [caml_string_of_jsstring(hex)];
    },
  };
  return linearization_variant_of_json(
    ['EndoCoefficient'],
    non_constants,
    args_of_json,
    json
  );
};

// Provides: linearization_polish_token_for_ocaml_evaluation_order_of_json
// Requires: linearization_variant_of_json, linearization_constant_of_json, linearization_constant_term_of_json, linearization_column_of_json, linearization_feature_flag_of_json
var linearization_polish_token_for_ocaml_evaluation_order_of_json = function (
  json
) {
  var non_constants = [
    'Constant',
    'Challenge',
    'AlphaPow',
    'Cell',
    'UnnormalizedLagrangeBasis',
    'Pow',
    'PushFromCache',
    'IfFeature',
    'Else',
  ];
  var args_of_json = {
    Constant: function (constant_term) {
      return [linearization_constant_term_of_json(constant_term)];
    },
    Challenge: function (challenge_term) {
      return [
        linearization_constant_of_json(
          ['Alpha', 'Beta', 'Gamma', 'JointCombiner'],
          challenge_term
        ),
      ];
    },
    AlphaPow: function (n) {
      return [n];
    },
    Cell: function (column_row) {
      return [
        linearization_column_of_json(column_row[0]),
        linearization_constant_of_json(['Curr', 'Next'], column_row[1]),
      ];
    },
    UnnormalizedLagrangeBasis: function (zk_rows_offset) {
      return [zk_rows_offset[0] ? 1 : 0, zk_rows_offset[1]];
    },
    Pow: function (n) {
      return [n];
    },
    PushFromCache: function (i) {
      return [i];
    },
    IfFeature: function (flag_count) {
      return [linearization_feature_flag_of_json(flag_count[0]), flag_count[1]];
    },
    Else: function (n) {
      return [n];
    },
  };
  return linearization_variant_of_json(
    [
      'VanishesOnZeroKnowledgeAndPreviousRows',
      'PermutationVanishingPolynomial',
      'Identity',
      'Double',
      'Square',
      'AddSecondAndFirst',
      'SubFirstFromSecond',
      'MulSecondByFirst',
      'PopIntoCache',
    ],
    non_constants,
    args_of_json,
    json
  );
};

// Provides: linearization_tokens_of_json
// Requires: linearization_polish_token_for_ocaml_evaluation_order_of_json, caml_string_of_jsstring
var linearization_tokens_of_json = function (json) {
  var tokens_of_json = function (tokens) {
    return [0].concat(
      tokens.map(linearization_polish_token_for_ocaml_evaluation_order_of_json)
    );
  };
  var terms = JSON.parse(json);
  var index_terms = terms[2].map(function (column_tokens) {
    return [
      0,
      caml_string_of_jsstring(column_tokens[0]),
      tokens_of_json(column_tokens[1]),
    ];
  });
  return [
    0,
    tokens_of_json(terms[0]),
    tokens_of_json(terms[1]),
    [0].concat(index_terms),
  ];
};

// Provides: linearization_feature_flags_to_json
var linearization_feature_flags_to_json = function (feature_flags) {
  // [None] is 0, and [Some flags] is [0, flags].
  if (feature_flags === 0) {
    return 'null';
  }
  var flags = feature_flags[1];
  var lookup_features = flags[7];
  var patterns = lookup_features[1];
  return JSON.stringify({
    range_check0: !!flags[1],
    range_check1: !!flags[2],
    foreign_field_add: !!flags[3],
    foreign_field_mul: !!flags[4],
    xor: !!flags[5],
    rot: !!flags[6],
    lookup_features: {
      patterns: {
        xor: !!patterns[1],
        lookup: !!patterns[2],
        range_check: !!patterns[3],
        foreign_field_mul: !!patterns[4],
      },
      joint_lookup_used: !!lookup_features[2],
      uses_runtime_tables: !!lookup_features[3],
    },
  });
};

// Provides: fp_linearization_tokens
// Requires: kimchi_ffi, linearization_tokens_of_json, linearization_feature_flags_to_json
var fp_linearization_tokens = function (feature_flags) {
  return linearization_tokens_of_json(
    kimchi_ffi.fp_linearization_tokens(
      linearization_feature_flags_to_json(feature_flags)
    )
  );
};

// Provides: fq_linearization_tokens
// Requires: kimchi_ffi, linearization_tokens_of_json, linearization_feature_flags_to_json
var fq_linearization_tokens = function (feature_flags) {
  return linearization_tokens_of_json(
    kimchi_ffi.fq_linearization_tokens(
      linearization_feature_flags_to_json(feature_flags)
    )
  );
};
