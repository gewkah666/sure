class OtherAsset < ApplicationRecord
  include Accountable

  PHYSICAL = :physical
  VIRTUAL = :virtual

  # First-wave item categories. Adding a category means a key here, locale
  # copy, and optional metadata keys — not a new Accountable type.
  SUBTYPES = {
    "digital_electronics" => { short: "Electronics", long: "Digital Electronics", kind: PHYSICAL },
    "jewelry" => { short: "Jewelry", long: "Jewelry", kind: PHYSICAL },
    "watches" => { short: "Watches", long: "Watches", kind: PHYSICAL },
    "cameras_lenses" => { short: "Cameras", long: "Cameras & Lenses", kind: PHYSICAL },
    "musical_instruments" => { short: "Instruments", long: "Musical Instruments", kind: PHYSICAL },
    "furniture_home" => { short: "Furniture", long: "Furniture & Home", kind: PHYSICAL },
    "collectibles" => { short: "Collectibles", long: "Collectibles", kind: PHYSICAL },
    "vehicle_accessories" => { short: "Vehicle Gear", long: "Vehicle Accessories", kind: PHYSICAL },
    "other_physical" => { short: "Other Physical", long: "Other Physical Item", kind: PHYSICAL },
    "domain_names" => { short: "Domains", long: "Domain Names", kind: VIRTUAL },
    "game_assets" => { short: "Game Assets", long: "Game Assets", kind: VIRTUAL },
    "digital_collectibles" => { short: "Digital Collectibles", long: "Digital Collectibles", kind: VIRTUAL },
    "software_licenses" => { short: "Software", long: "Software & Licenses", kind: VIRTUAL },
    "other_virtual" => { short: "Other Virtual", long: "Other Virtual Item", kind: VIRTUAL }
  }.freeze

  # Extension keys the form may show for a category. Unknown keys are dropped
  # on save so the UI and stored JSON stay aligned.
  METADATA_KEYS = {
    "digital_electronics" => %w[storage color],
    "jewelry" => %w[material metal_purity],
    "watches" => %w[case_size_mm movement],
    "cameras_lenses" => %w[focal_length mount],
    "musical_instruments" => %w[finish],
    "furniture_home" => %w[dimensions material],
    "collectibles" => %w[edition year],
    "vehicle_accessories" => %w[compatible_models],
    "other_physical" => [],
    "domain_names" => %w[registrar expiry_date],
    "game_assets" => %w[platform game],
    "digital_collectibles" => %w[platform token_id],
    "software_licenses" => %w[license_type seats],
    "other_virtual" => []
  }.freeze

  CONDITIONS = %w[new like_new excellent good fair poor].freeze

  validates :subtype, inclusion: { in: SUBTYPES.keys }, allow_blank: true
  validates :condition, inclusion: { in: CONDITIONS }, allow_blank: true

  before_validation :normalize_item_metadata

  class << self
    def color
      "#12B76A"
    end

    def icon
      "plus"
    end

    def classification
      "asset"
    end

    def metadata_keys_for(subtype)
      METADATA_KEYS.fetch(subtype.to_s, [])
    end

    def kind_for(subtype)
      SUBTYPES.dig(subtype.to_s, :kind)
    end

    def kind_label_for(kind)
      I18n.t("other_assets.kinds.#{kind}", default: kind.to_s.humanize)
    end

    # Grouped options for the create/edit select: physical then virtual.
    def subtypes_grouped_for_select
      SUBTYPES.group_by { |_, meta| meta[:kind] }.map do |kind, entries|
        [
          kind_label_for(kind),
          entries.map { |key, _| [ long_subtype_label_for(key), key ] }
        ]
      end
    end

    def condition_options_for_select
      CONDITIONS.map { |key| [ condition_label_for(key), key ] }
    end

    def condition_label_for(condition)
      I18n.t("other_assets.conditions.#{condition}", default: condition.to_s.humanize)
    end

    def metadata_label_for(key)
      I18n.t("other_assets.metadata.#{key}", default: key.to_s.humanize)
    end
  end

  def physical?
    self.class.kind_for(subtype) == PHYSICAL
  end

  def virtual?
    self.class.kind_for(subtype) == VIRTUAL
  end

  def metadata_keys
    self.class.metadata_keys_for(subtype)
  end

  private
    def normalize_item_metadata
      allowed = self.class.metadata_keys_for(subtype)
      raw = item_metadata.is_a?(Hash) ? item_metadata : {}
      self.item_metadata = raw.stringify_keys.slice(*allowed).transform_values { |v| v.to_s.strip.presence }.compact
    end
end
