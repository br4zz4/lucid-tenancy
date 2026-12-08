module Lucid
  module Tenancy
    # Base class of every error raised by Lucid::Tenancy itself.
    class Error < StandardError
      # The identifier does not become a valid schema name.
      class InvalidIdentifier < Error; end

      # The identifier is a name the gem never uses for a tenant (public, the template, pg_*...).
      class ReservedIdentifier < Error; end

      # No tenant matches the given identifier.
      class TenantNotFound < Error; end

      # The tenant schema already exists.
      class AlreadyProvisioned < Error; end

      # Another tenant already uses the identifier given to a rename.
      class IdentifierTaken < Error; end

      # A tenant cannot be renamed while its schema is the active one.
      class TenantActive < Error; end

      # A migration did not declare +tenancy :tenant+ or +tenancy :shared+.
      class MissingTenancyDeclaration < Error; end

      # A tenant schema has no +schema_migrations+ table; run +lucid:tenancy:baseline+ for it.
      class MissingMigrationTable < Error; end

      # The database connection goes through a transaction-mode pooler, which loses the +search_path+.
      class PooledConnection < Error; end

      # The schema of a tenant does not exist yet; provision it before migrating it.
      class NotProvisioned < Error; end

      # The tenant model was declared twice with different settings.
      class ConfigurationConflict < Error; end
    end
  end
end
