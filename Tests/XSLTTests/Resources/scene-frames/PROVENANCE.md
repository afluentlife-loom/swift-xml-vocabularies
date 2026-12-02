# The scene frame contract's golden frames

`golden-frames.txt` is cl-xml-vocabularies
`docs/investigations/plan-0250/golden-frames.txt` as branch play/m5-scene
carries it at 76daa1bf (cl plan-0250, before its landing on main),
unchanged: SHA-256
dc9d533a827ab5148853f4e6d70b013fca378294d8d73871ea02207e9263b304, 22 frames
one per line, each in the canonical frame form of the cl repo's
`docs/backlog/xforms-scene.xhtml` §4 (namespace
`http://afluentlife.com/ns/ui-scene`). The CL engine's xforms suite (XSC1)
holds its producer to these bytes; `SceneFrameTests` holds this package's
parsers and serializer to them (cl plan-0238).
