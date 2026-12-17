import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/learn/anatomy/heart_structure_catalog.dart';

void main() {
  test('every bridge node name exists in the shipped GLB', () {
    final bytes = File('web/heart_explorer/heart-natural.glb').readAsBytesSync();
    expect(ascii.decode(bytes.sublist(0, 4)), 'glTF');
    final view = ByteData.sublistView(bytes);
    var offset = 12;
    Map<String, dynamic>? gltf;
    while (offset < bytes.length) {
      final length = view.getUint32(offset, Endian.little);
      final type = ascii.decode(bytes.sublist(offset + 4, offset + 8));
      if (type == 'JSON') {
        gltf = jsonDecode(
          utf8.decode(bytes.sublist(offset + 8, offset + 8 + length)).trim(),
        ) as Map<String, dynamic>;
        break;
      }
      offset += 8 + length;
    }
    expect(gltf, isNotNull);
    final names = {
      for (final node in gltf!['nodes'] as List<dynamic>)
        if (node is Map<String, dynamic> && node['name'] is String)
          node['name'] as String,
    };
    for (final namesForStructure in HeartStructureCatalog.glbNodeNames.values) {
      for (final name in namesForStructure) {
        expect(names, contains(name), reason: 'Unverified GLB node: $name');
      }
    }
  });

  test('missing anatomy is explicitly listed as schematic-only', () {
    expect(HeartStructureCatalog.supports('left_atrium'), isTrue);
    expect(HeartStructureCatalog.supports('sa_node'), isFalse);
    expect(HeartStructureCatalog.schematicOnly, contains('purkinje'));
    expect(HeartStructureCatalog.schematicOnly, contains('lungs'));
  });
}
