# The unattended refresh's target lists - sourced by make/refresh-on-server.sh (the server's
# timers) and .github/workflows/refresh-data.yml (a manual run). A target is <domain> or
# <domain>:<make goal>.
#   nightly  (Mon-Sat)  the Seimas/officials core
#   weekly   (Sunday)   the core + the registers and the domains that match persons
#   monthly  (the 3rd)  the heavy NBFC public-spending fetch and Sodra
CORE="taxonomies calendar admin-units seimas seimas:photos seimas:votes seimas:bills seimas:videos officials"
# facilities:institutions, not facilities: the KVR heritage download was withdrawn from data.gov.lt
# (etl/facilities/Makefile), and one dead source must not hold back the schools and clinics
REGISTERS="legal-entities facilities:institutions procurement land-acquisitions taxes insolvency eu-funds declarations elections vtek"
MONTHLY="public-spending sodra"

# <schedule> -> its targets
targets_of() {
    case "$1" in
        nightly) echo "$CORE" ;;
        weekly)  echo "$CORE $REGISTERS" ;;
        monthly) echo "$MONTHLY" ;;
        *) return 1 ;;
    esac
}
