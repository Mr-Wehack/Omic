components {
  id: "component"
  component: "/src/component.script"
  properties {
    id: "comp_type"
    value: "resistor"
    type: PROPERTY_TYPE_HASH
  }
  properties {
    id: "value"
    value: "20.0"
    type: PROPERTY_TYPE_NUMBER
  }
}
embedded_components {
  id: "sprite"
  type: "sprite"
  data: "default_animation: \"resistor_real_dark\"\n"
  "material: \"/builtins/materials/sprite.material\"\n"
  "size {\n"
  "  x: 210.0\n"
  "  y: 90.0\n"
  "}\n"
  "textures {\n"
  "  sampler: \"texture_sampler\"\n"
  "  texture: \"/assets/components.atlas\"\n"
  "}\n"
  ""
}
embedded_components {
  id: "band_1"
  type: "sprite"
  data: "default_animation: \"white\"\n"
  "material: \"/builtins/materials/sprite.material\"\n"
  "size {\n"
  "  x: 10.0\n"
  "  y: 90.0\n"
  "}\n"
  "size_mode: SIZE_MODE_MANUAL\n"
  "textures {\n"
  "  sampler: \"texture_sampler\"\n"
  "  texture: \"/assets/components.atlas\"\n"
  "}\n"
  ""
  position {
    x: -79.0
    z: 0.1
  }
  scale {
    y: 1.001
  }
}
embedded_components {
  id: "band_2"
  type: "sprite"
  data: "default_animation: \"white\"\n"
  "material: \"/builtins/materials/sprite.material\"\n"
  "size {\n"
  "  x: 10.0\n"
  "  y: 70.0\n"
  "}\n"
  "size_mode: SIZE_MODE_MANUAL\n"
  "textures {\n"
  "  sampler: \"texture_sampler\"\n"
  "  texture: \"/assets/components.atlas\"\n"
  "}\n"
  ""
  position {
    x: -39.0
    z: 0.1
  }
  scale {
    y: 1.001
  }
}
embedded_components {
  id: "band_3"
  type: "sprite"
  data: "default_animation: \"white\"\n"
  "material: \"/builtins/materials/sprite.material\"\n"
  "size {\n"
  "  x: 10.0\n"
  "  y: 70.0\n"
  "}\n"
  "size_mode: SIZE_MODE_MANUAL\n"
  "textures {\n"
  "  sampler: \"texture_sampler\"\n"
  "  texture: \"/assets/components.atlas\"\n"
  "}\n"
  ""
  position {
    z: 0.1
  }
  scale {
    y: 1.001
  }
}
embedded_components {
  id: "band_4"
  type: "sprite"
  data: "default_animation: \"white\"\n"
  "material: \"/builtins/materials/sprite.material\"\n"
  "size {\n"
  "  x: 10.0\n"
  "  y: 70.0\n"
  "}\n"
  "size_mode: SIZE_MODE_MANUAL\n"
  "textures {\n"
  "  sampler: \"texture_sampler\"\n"
  "  texture: \"/assets/components.atlas\"\n"
  "}\n"
  ""
  position {
    x: 39.0
    z: 0.1
  }
  scale {
    y: 1.001
  }
}
embedded_components {
  id: "band_5"
  type: "sprite"
  data: "default_animation: \"white\"\n"
  "material: \"/builtins/materials/sprite.material\"\n"
  "size {\n"
  "  x: 10.0\n"
  "  y: 90.0\n"
  "}\n"
  "size_mode: SIZE_MODE_MANUAL\n"
  "textures {\n"
  "  sampler: \"texture_sampler\"\n"
  "  texture: \"/assets/components.atlas\"\n"
  "}\n"
  ""
  position {
    x: 79.0
    z: 0.1
  }
  scale {
    y: 1.001
  }
}