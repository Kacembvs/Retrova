// Fonctions de l'OSD de MAME inutiles pour Rétrova (sockets, ptty) : simples bouchons.
#include "modules/file/posixfile.h"
#include "osdcore.h"
#include <cstdlib>

const char *osd_getenv(const char *name) { return std::getenv(name); }

bool posix_check_socket_path(std::string const &) noexcept { return false; }
std::error_condition posix_open_socket(std::string const &, std::uint32_t, osd_file::ptr &, std::uint64_t &) noexcept
{ return std::errc::not_supported; }
bool posix_check_domain_path(std::string const &) noexcept { return false; }
std::error_condition posix_open_domain(std::string const &, std::uint32_t, osd_file::ptr &, std::uint64_t &) noexcept
{ return std::errc::not_supported; }
bool posix_check_ptty_path(std::string const &) noexcept { return false; }
std::error_condition posix_open_ptty(std::uint32_t, osd_file::ptr &, std::uint64_t &, std::string &) noexcept
{ return std::errc::not_supported; }
