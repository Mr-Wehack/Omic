components {
  id: "component"
  component: "/src/component.script"
  properties {
    id: "comp_type"
    value: "direct_voltage_source"
    type: PROPERTY_TYPE_HASH
  }
  properties {
    id: "value"
    value: "10.0"
    type: PROPERTY_TYPE_NUMBER
  }
}
embedded_components {
  id: "sprite"
  type: "sprite"
  data: "default_animation: \"direct_voltage_source_real_dark\"\n"
  "material: \"/builtins/materials/sprite.material\"\n"
  "textures {\n"
  "  sampler: \"texture_sampler\"\n"
  "  texture: \"/assets/components.atlas\"\n"
  "}\n"
  ""
}