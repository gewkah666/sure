# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Accounts', type: :request do
  let(:family) do
    Family.create!(
      name: 'API Family',
      currency: 'USD',
      locale: 'en',
      date_format: '%m-%d-%Y'
    )
  end

  let(:user) do
    family.users.create!(
      email: 'api-user@example.com',
      password: 'password123',
      password_confirmation: 'password123'
    )
  end

  let(:api_key) do
    key = ApiKey.generate_secure_key
    ApiKey.create!(
      user: user,
      name: 'API Docs Key',
      key: key,
      scopes: %w[read_write],
      source: 'web'
    )
  end

  let(:api_key_without_read_scope) do
    key = ApiKey.generate_secure_key
    # Valid persisted API keys can only be read/read_write; this intentionally
    # bypasses validations to document the runtime insufficient-scope response.
    ApiKey.new(
      user: user,
      name: 'No Read Docs Key',
      key: key,
      display_key: key,
      scopes: %w[write],
      source: 'web'
    ).tap { |api_key| api_key.save!(validate: false) }
  end

  let(:read_only_api_key) do
    key = ApiKey.generate_secure_key
    ApiKey.create!(
      user: user,
      name: 'Read Only Docs Key',
      key: key,
      scopes: %w[read],
      source: 'web'
    )
  end

  let(:guest) do
    family.users.create!(
      email: 'api-guest@example.com',
      password: 'password123',
      password_confirmation: 'password123',
      role: 'guest'
    )
  end

  let(:guest_api_key) do
    key = ApiKey.generate_secure_key
    ApiKey.create!(
      user: guest,
      name: 'Guest Docs Key',
      key: key,
      scopes: %w[read_write],
      source: 'web'
    )
  end

  let(:'X-Api-Key') { api_key.plain_key }

  let!(:checking_account) do
    Account.create!(
      family: family,
      owner: user,
      name: 'Checking Account',
      balance: 1500.50,
      currency: 'USD',
      accountable: Depository.create!
    )
  end

  let!(:savings_account) do
    Account.create!(
      family: family,
      owner: user,
      name: 'Savings Account',
      balance: 10000.00,
      currency: 'USD',
      accountable: Depository.create!
    )
  end

  let!(:credit_card) do
    Account.create!(
      family: family,
      owner: user,
      name: 'Credit Card',
      balance: -500.00,
      currency: 'USD',
      accountable: CreditCard.create!
    )
  end

  path '/api/v1/accounts' do
    get 'List accounts' do
      tags 'Accounts'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'
      parameter name: :page, in: :query, type: :integer, required: false,
                description: 'Page number (default: 1)'
      parameter name: :per_page, in: :query, type: :integer, required: false, description: API_PER_PAGE_DESCRIPTION
      parameter name: :include_disabled, in: :query, type: :boolean, required: false,
                description: 'Include disabled accounts in the response: true or false (also 1 or 0, any case). Defaults to false; any other value returns 422.'

      response '200', 'accounts listed' do
        schema '$ref' => '#/components/schemas/AccountCollection'

        run_test!
      end

      response '200', 'accounts paginated' do
        schema '$ref' => '#/components/schemas/AccountCollection'

        let(:page) { 1 }
        let(:per_page) { 2 }

        run_test!
      end

      response '422', 'invalid include_disabled' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:include_disabled) { 'yes' }

        run_test!
      end
    end

    post 'Create an other asset account' do
      tags 'Accounts'
      security [ { apiKeyAuth: [] } ]
      consumes 'application/json'
      produces 'application/json'
      parameter name: :body, in: :body, required: true, schema: {
        type: :object,
        required: %w[account],
        properties: {
          account: {
            type: :object,
            required: %w[name subtype],
            properties: {
              name: { type: :string, description: 'What the user calls this item' },
              subtype: { type: :string, description: 'One of the Other Asset categories' },
              purchase_price: { type: :number, description: 'Optional purchase price; must not be negative' },
              purchase_date: { type: :string, format: :date, description: 'Optional purchase date; not a future date' },
              brand: { type: :string },
              model: { type: :string },
              specs: { type: :string },
              condition: { type: :string },
              serial_number: { type: :string },
              item_metadata: { type: :object, description: 'Category-specific details' },
              mainland_china: { type: :boolean },
              auto_valuation_enabled: { type: :boolean },
              valuation_provider: { type: :string },
              valuation_interval_days: { type: :integer, minimum: 1, maximum: 90 },
              external_id: { type: :string, description: 'Optional idempotency key; a resubmit returns the existing account' }
            }
          }
        }
      }

      let(:body) do
        {
          account: {
            name: 'iPhone 15 Pro',
            subtype: 'digital_electronics',
            brand: 'Apple',
            purchase_price: 6000,
            purchase_date: 1.year.ago.to_date.to_s
          }
        }
      end

      response '201', 'account created' do
        schema '$ref' => '#/components/schemas/AccountDetail'

        run_test!
      end

      response '401', 'unauthorized' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:'X-Api-Key') { nil }

        run_test!
      end

      response '403', 'insufficient scope' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:'X-Api-Key') { read_only_api_key.plain_key }

        run_test!
      end

      response '403', 'guest forbidden' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:'X-Api-Key') { guest_api_key.plain_key }

        run_test!
      end

      response '422', 'unknown subtype' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:body) { { account: { name: 'iPhone', subtype: 'antique_books' } } }

        run_test!
      end
    end
  end

  path '/api/v1/accounts/{id}' do
    parameter name: :id, in: :path, required: true, description: 'Account ID',
              schema: { type: :string, format: :uuid }

    get 'Retrieve an account' do
      tags 'Accounts'
      security [ { apiKeyAuth: [] } ]
      produces 'application/json'
      parameter name: :include_disabled, in: :query, type: :boolean, required: false,
                description: 'Allow retrieving a disabled account: true or false (also 1 or 0, any case). Defaults to false; any other value returns 422.'

      let(:id) { checking_account.id }

      response '200', 'account retrieved' do
        schema '$ref' => '#/components/schemas/AccountDetail'

        run_test!
      end

      response '401', 'unauthorized' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:id) { checking_account.id }
        let(:'X-Api-Key') { nil }

        run_test!
      end

      response '403', 'insufficient scope' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:id) { checking_account.id }
        let(:'X-Api-Key') { api_key_without_read_scope.plain_key }

        run_test!
      end

      response '404', 'account not found' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:id) { SecureRandom.uuid }

        run_test!
      end

      response '422', 'invalid include_disabled' do
        schema '$ref' => '#/components/schemas/ErrorResponse'

        let(:include_disabled) { 'yes' }

        run_test!
      end
    end
  end
end
