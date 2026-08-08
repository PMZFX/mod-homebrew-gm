/*
 * Copyright (C) 2026 HomebrewGM contributors
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

#include "AccountMgr.h"
#include "Chat.h"
#include "ChatCommand.h"
#include "Config.h"
#include "DBCStores.h"
#include "DatabaseEnv.h"
#include "Group.h"
#include "Log.h"
#include "ObjectAccessor.h"
#include "ObjectMgr.h"
#include "Player.h"
#include "Playerbots.h"
#include "RBAC.h"
#include "ScriptMgr.h"
#include "SpellInfo.h"
#include "SpellMgr.h"
#include "Util.h"
#include "WorldPacket.h"
#include "WorldSession.h"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <deque>
#include <mutex>
#include <set>
#include <shared_mutex>
#include <sstream>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace
{
char const* const kAddonPrefix = "HGM";
char const* const kModuleName = "mod-homebrew-gm";
char const* const kProtocolVersion = "2";
char const kFieldSeparator = '~';
uint32 constexpr kObserveTimeoutMs = 15000;
uint32 constexpr kObserveRetryMs = 250;

struct PendingObservation
{
    std::string targetName;
    std::string token;
    uint32 remainingMs = kObserveTimeoutMs;
    uint32 retryMs = 0;
};

std::mutex gPendingObservationMutex;
std::unordered_map<uint32, PendingObservation> gPendingObservations;

bool IsEnabled()
{
    return sConfigMgr->GetOption<bool>("HomebrewGM.Enable", true);
}

bool ConsoleLogsEnabled()
{
    return sConfigMgr->GetOption<bool>("HomebrewGM.EnableConsoleLogs", false);
}

std::string Trim(std::string const& value)
{
    size_t const first = value.find_first_not_of(" \t\r\n");
    if (first == std::string::npos)
        return "";

    size_t const last = value.find_last_not_of(" \t\r\n");
    return value.substr(first, last - first + 1);
}

std::string ToUpper(std::string value)
{
    std::transform(value.begin(), value.end(), value.begin(), [](unsigned char character)
    {
        return static_cast<char>(std::toupper(character));
    });
    return value;
}

std::pair<std::string, std::string> SplitOnce(std::string const& value, char separator)
{
    size_t const position = value.find(separator);
    if (position == std::string::npos)
        return { value, "" };

    return { value.substr(0, position), value.substr(position + 1) };
}

std::vector<std::string> Split(std::string const& value)
{
    std::vector<std::string> fields;
    size_t start = 0;
    while (start <= value.size())
    {
        size_t const position = value.find(kFieldSeparator, start);
        if (position == std::string::npos)
        {
            fields.emplace_back(value.substr(start));
            break;
        }

        fields.emplace_back(value.substr(start, position - start));
        start = position + 1;
    }
    return fields;
}

std::string Encode(std::string const& value)
{
    std::ostringstream output;
    char const* const hex = "0123456789ABCDEF";

    for (unsigned char character : value)
    {
        if (character == '%' || character == '~' || character == '\r' || character == '\n')
        {
            output << '%';
            output << hex[(character >> 4) & 0x0F];
            output << hex[character & 0x0F];
        }
        else
            output << static_cast<char>(character);
    }

    return output.str();
}

std::string Decode(std::string const& value)
{
    std::string output;
    output.reserve(value.size());

    auto hexValue = [](char character) -> int
    {
        if (character >= '0' && character <= '9')
            return character - '0';
        character = static_cast<char>(std::toupper(static_cast<unsigned char>(character)));
        if (character >= 'A' && character <= 'F')
            return character - 'A' + 10;
        return -1;
    };

    for (size_t index = 0; index < value.size(); ++index)
    {
        if (value[index] == '%' && index + 2 < value.size())
        {
            int const high = hexValue(value[index + 1]);
            int const low = hexValue(value[index + 2]);
            if (high >= 0 && low >= 0)
            {
                output.push_back(static_cast<char>((high << 4) | low));
                index += 2;
                continue;
            }
        }
        output.push_back(value[index]);
    }

    return output;
}

void SendAddonPacket(Player* player, std::string const& opcode, std::string const& payload = "")
{
    if (!player || !player->GetSession())
        return;

    std::string wire = std::string(kAddonPrefix) + "\t" + opcode;
    if (!payload.empty())
        wire += std::string(1, kFieldSeparator) + payload;

    if (ConsoleLogsEnabled())
        LOG_INFO("module", "HomebrewGM TX [{}]", wire);

    WorldPacket packet;
    ChatHandler::BuildChatPacket(packet, CHAT_MSG_WHISPER, LANG_ADDON, player, nullptr, wire.c_str());
    player->SendDirectMessage(&packet);
}

bool ExtractPayload(uint32 language, std::string const& message, std::string& payload)
{
    if (language != LANG_ADDON)
        return false;

    payload = Trim(message);
    if (payload.rfind(kAddonPrefix, 0) == 0)
    {
        payload.erase(0, std::char_traits<char>::length(kAddonPrefix));
        while (!payload.empty() && (payload.front() == '\t' || payload.front() == ' '))
            payload.erase(payload.begin());
    }

    return !payload.empty();
}

bool HasPermission(Player* requester, uint32 permission)
{
    return requester && requester->GetSession() && requester->GetSession()->HasPermission(permission);
}

bool CanManage(Player* requester, Player* target)
{
    if (!requester || !target || !requester->GetSession())
        return false;

    ChatHandler handler(requester->GetSession());
    return !handler.HasLowerSecurity(target);
}

Player* FindOnlinePlayer(std::string name)
{
    name = Trim(name);
    if (!normalizePlayerName(name))
        return nullptr;
    return ObjectAccessor::FindPlayerByName(name, false);
}

std::string ZoneName(Player* requester, Player* target)
{
    if (!requester || !requester->GetSession() || !target)
        return "Unknown";

    if (AreaTableEntry const* area = sAreaTableStore.LookupEntry(target->GetZoneId()))
        return area->area_name[requester->GetSession()->GetSessionDbcLocale()];

    return "Unknown";
}

std::string BuildPlayerPayload(
    Player* requester, Player* target, std::string const& token,
    bool includeAutonomy = false)
{
    std::ostringstream output;
    output << Encode(token) << kFieldSeparator
           << target->GetGUID().GetCounter() << kFieldSeparator
           << Encode(target->GetName()) << kFieldSeparator
           << static_cast<uint32>(target->GetLevel()) << kFieldSeparator
           << static_cast<uint32>(target->getClass()) << kFieldSeparator
           << static_cast<uint32>(target->getRace()) << kFieldSeparator
           << target->GetZoneId() << kFieldSeparator
           << target->GetMapId() << kFieldSeparator
           << (target->IsAlive() ? 1 : 0) << kFieldSeparator
           << (target->IsInCombat() ? 1 : 0) << kFieldSeparator
           << (target->IsGameMaster() ? 1 : 0) << kFieldSeparator
           << (target->GetGroup() ? 1 : 0) << kFieldSeparator
           << (target->GetSession() ? target->GetSession()->GetLatency() : 0) << kFieldSeparator
           << (target->GetSession() ? target->GetSession()->GetAccountId() : 0) << kFieldSeparator
           << Encode(ZoneName(requester, target));
    if (includeAutonomy)
        output << kFieldSeparator;
    return output.str();
}

std::string BuildDetailPayload(Player* requester, Player* target, std::string const& token)
{
    std::ostringstream output;
    output << BuildPlayerPayload(requester, target, token) << kFieldSeparator
           << target->GetHealth() << kFieldSeparator
           << target->GetMaxHealth() << kFieldSeparator
           << target->GetPower(target->getPowerType()) << kFieldSeparator
           << target->GetMaxPower(target->getPowerType()) << kFieldSeparator
           << target->GetMoney() << kFieldSeparator
           << static_cast<uint32>(target->GetAverageItemLevel());
    if (sPlayerbotsMgr.GetPlayerbotAI(target))
        output << kFieldSeparator;
    return output.str();
}

void SendError(Player* requester, std::string const& token, std::string const& code, std::string const& message)
{
    SendAddonPacket(requester, "ERROR", Encode(token) + kFieldSeparator + code + kFieldSeparator + Encode(message));
}

void SendPlayers(Player* requester, std::string const& token)
{
    if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_ACCOUNT_ONLINE_LIST) &&
        !HasPermission(requester, rbac::RBAC_PERM_COMMAND_PINFO))
    {
        SendError(requester, token, "PERMISSION", "You do not have permission to list online players.");
        return;
    }

    SendAddonPacket(requester, "PLAYERS_BEGIN", Encode(token));
    uint32 count = 0;

    std::shared_lock<std::shared_mutex> lock(*HashMapHolder<Player>::GetLock());
    for (auto const& [guid, player] : ObjectAccessor::GetPlayers())
    {
        (void)guid;
        if (!player || !player->GetSession() || sPlayerbotsMgr.GetPlayerbotAI(player))
            continue;

        SendAddonPacket(requester, "PLAYER", BuildPlayerPayload(requester, player, token));
        ++count;
    }

    SendAddonPacket(requester, "PLAYERS_END", Encode(token) + kFieldSeparator + std::to_string(count));
}

void SendBots(Player* requester, std::string const& token)
{
    if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_ACCOUNT_ONLINE_LIST) &&
        !HasPermission(requester, rbac::RBAC_PERM_COMMAND_PINFO))
    {
        SendError(requester, token, "PERMISSION", "You do not have permission to list online bots.");
        return;
    }

    SendAddonPacket(requester, "BOTS_BEGIN", Encode(token));
    uint32 count = 0;

    std::shared_lock<std::shared_mutex> lock(*HashMapHolder<Player>::GetLock());
    for (auto const& [guid, player] : ObjectAccessor::GetPlayers())
    {
        (void)guid;
        if (!player || !player->GetSession() || !sPlayerbotsMgr.GetPlayerbotAI(player))
            continue;

        SendAddonPacket(
            requester, "BOT",
            BuildPlayerPayload(requester, player, token, true));
        ++count;
    }

    SendAddonPacket(requester, "BOTS_END", Encode(token) + kFieldSeparator + std::to_string(count));
}

void SendPlayerDetail(Player* requester, std::string const& token, std::string const& encodedName)
{
    if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_PINFO))
    {
        SendError(requester, token, "PERMISSION", "You do not have permission to inspect players.");
        return;
    }

    Player* target = FindOnlinePlayer(Decode(encodedName));
    if (!target)
    {
        SendError(requester, token, "NOT_FOUND", "That player is not online.");
        return;
    }

    if (!CanManage(requester, target))
    {
        SendError(requester, token, "SECURITY", "That player has a higher security level.");
        return;
    }

    SendAddonPacket(requester, "DETAIL", BuildDetailPayload(requester, target, token));
}

void SendCommandCatalog(Player* requester, std::string const& token)
{
    if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_COMMANDS))
    {
        SendError(requester, token, "PERMISSION", "You do not have permission to list commands.");
        return;
    }

    ChatHandler handler(requester->GetSession());
    std::deque<std::string> queue;
    std::set<std::string> seen;
    queue.emplace_back("");

    SendAddonPacket(requester, "COMMANDS_BEGIN", Encode(token));
    uint32 count = 0;

    while (!queue.empty() && count < 1000)
    {
        std::string const prefix = queue.front();
        queue.pop_front();

        for (std::string const& command : Acore::ChatCommands::GetAutoCompletionsFor(handler, prefix))
        {
            if (!seen.insert(command).second)
                continue;

            SendAddonPacket(requester, "COMMAND", Encode(token) + kFieldSeparator + Encode(command));
            queue.push_back(command);
            ++count;
            if (count >= 1000)
                break;
        }
    }

    SendAddonPacket(requester, "COMMANDS_END", Encode(token) + kFieldSeparator + std::to_string(count));
}

bool DispatchCommand(Player* requester, std::string const& command)
{
    ChatHandler handler(requester->GetSession());
    return Acore::ChatCommands::TryExecuteCommand(handler, command);
}

void SendActionResult(Player* requester, std::string const& token, bool success, std::string const& code, std::string const& message)
{
    std::ostringstream output;
    output << Encode(token) << kFieldSeparator
           << (success ? 1 : 0) << kFieldSeparator
           << code << kFieldSeparator
           << Encode(message);
    SendAddonPacket(requester, "ACTION_ACK", output.str());
}

void SendObserveResult(Player* requester, std::string const& token, bool success, std::string const& code, std::string const& message)
{
    std::ostringstream output;
    output << Encode(token) << kFieldSeparator
           << (success ? 1 : 0) << kFieldSeparator
           << code << kFieldSeparator
           << Encode(message);
    SendAddonPacket(requester, "OBSERVE_ACK", output.str());
}

void ClearPendingObservation(Player* requester)
{
    if (!requester)
        return;

    std::lock_guard<std::mutex> lock(gPendingObservationMutex);
    gPendingObservations.erase(requester->GetGUID().GetCounter());
}

void QueueObservation(Player* requester, Player* target, std::string const& token)
{
    PendingObservation pending;
    pending.targetName = target->GetName();
    pending.token = token;

    std::lock_guard<std::mutex> lock(gPendingObservationMutex);
    gPendingObservations[requester->GetGUID().GetCounter()] = std::move(pending);
}

void UpdateObservation(Player* requester, uint32 diff)
{
    if (!requester)
        return;

    PendingObservation pending;
    bool attempt = false;
    bool expired = false;
    {
        std::lock_guard<std::mutex> lock(gPendingObservationMutex);
        auto const key = requester->GetGUID().GetCounter();
        auto itr = gPendingObservations.find(key);
        if (itr == gPendingObservations.end())
            return;

        if (diff >= itr->second.remainingMs)
        {
            pending = itr->second;
            gPendingObservations.erase(itr);
            expired = true;
        }
        else
        {
            itr->second.remainingMs -= diff;
            if (diff >= itr->second.retryMs)
            {
                itr->second.retryMs = kObserveRetryMs;
                pending = itr->second;
                attempt = true;
            }
            else
                itr->second.retryMs -= diff;
        }
    }

    if (expired)
    {
        SendObserveResult(requester, pending.token, false, "TIMEOUT", "Could not get close enough to that bot to start bindsight.");
        return;
    }

    if (!attempt)
        return;

    Player* target = FindOnlinePlayer(pending.targetName);
    if (!target || !target->GetSession() || !sPlayerbotsMgr.GetPlayerbotAI(target))
    {
        ClearPendingObservation(requester);
        SendObserveResult(requester, pending.token, false, "NOT_FOUND", "That bot went offline before bindsight could start.");
        return;
    }

    if (!CanManage(requester, target))
    {
        ClearPendingObservation(requester);
        SendObserveResult(requester, pending.token, false, "SECURITY", "That bot now has a higher security level.");
        return;
    }

    if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_APPEAR) ||
        !HasPermission(requester, rbac::RBAC_PERM_COMMAND_BINDSIGHT) ||
        !HasPermission(requester, rbac::RBAC_PERM_COMMAND_UNBINDSIGHT))
    {
        ClearPendingObservation(requester);
        SendObserveResult(requester, pending.token, false, "PERMISSION", "Appear, bindsight, or unbindsight permission was removed.");
        return;
    }

    if (!requester->IsInWorld() || requester->IsBeingTeleported() || !target->IsInWorld() || target->IsBeingTeleported() ||
        requester->GetMapId() != target->GetMapId())
        return;

    requester->CastSpell(target, 6277, true);
    ClearPendingObservation(requester);
    SendObserveResult(requester, pending.token, true, "OK", "Now observing " + target->GetName() + ". Use Stop observing to return to your GM camera.");
    LOG_INFO("module", "HomebrewGM observe requester={} target={} success=1", requester->GetName(), target->GetName());
}

void RunAction(Player* requester, std::vector<std::string> const& fields)
{
    if (fields.size() < 3)
    {
        SendError(requester, "", "BAD_REQUEST", "The action request is incomplete.");
        return;
    }

    std::string const token = Decode(fields[0]);
    std::string const action = ToUpper(Decode(fields[1]));
    std::string const playerName = Decode(fields[2]);
    std::string const value = fields.size() > 3 ? Decode(fields[3]) : "";

    if (action == "STOP_OBSERVE")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_UNBINDSIGHT))
        {
            SendActionResult(requester, token, false, "PERMISSION", "Missing unbindsight permission.");
            return;
        }

        ClearPendingObservation(requester);
        requester->StopCastingBindSight();
        LOG_INFO("module", "HomebrewGM observe requester={} action=stop success=1", requester->GetName());
        SendActionResult(requester, token, true, "OK", "Stopped observing; your GM camera is restored.");
        return;
    }

    Player* target = FindOnlinePlayer(playerName);
    if (!target)
    {
        SendActionResult(requester, token, false, "NOT_FOUND", "That player is not online.");
        return;
    }

    if (!CanManage(requester, target))
    {
        SendActionResult(requester, token, false, "SECURITY", "That player has a higher security level.");
        return;
    }

    bool success = false;
    std::string message;

    if (action == "OBSERVE")
    {
        if (!sPlayerbotsMgr.GetPlayerbotAI(target))
            message = "Observe is restricted to online Playerbots.";
        else if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_APPEAR) ||
            !HasPermission(requester, rbac::RBAC_PERM_COMMAND_BINDSIGHT) ||
            !HasPermission(requester, rbac::RBAC_PERM_COMMAND_UNBINDSIGHT))
            message = "Missing appear, bindsight, or unbindsight permission.";
        else
        {
            requester->StopCastingBindSight();
            ClearPendingObservation(requester);
            success = DispatchCommand(requester, "appear " + target->GetName());
            if (success)
            {
                QueueObservation(requester, target, token);
                message = "Moving to " + target->GetName() + "; bindsight will start automatically.";
            }
            else
                message = "AzerothCore rejected the appear request.";
        }
    }
    else if (action == "SET_LEVEL" || action == "LEVEL_DELTA")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_CHARACTER_LEVEL))
            message = "Missing character-level permission.";
        else
        {
            int32 amount = std::atoi(value.c_str());
            int32 level = action == "SET_LEVEL" ? amount : static_cast<int32>(target->GetLevel()) + amount;
            level = std::max<int32>(1, std::min<int32>(DEFAULT_MAX_LEVEL, level));
            success = DispatchCommand(requester, "character level " + target->GetName() + " " + std::to_string(level));
            message = "Level command dispatched.";
        }
    }
    else if (action == "REVIVE")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_REVIVE))
            message = "Missing revive permission.";
        else
        {
            success = DispatchCommand(requester, "revive " + target->GetName());
            message = "Revive command dispatched.";
        }
    }
    else if (action == "HEAL")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_MODIFY_HP))
            message = "Missing modify-health permission.";
        else
        {
            target->SetFullHealth();
            Powers const power = target->getPowerType();
            if (power == POWER_RAGE || power == POWER_RUNIC_POWER)
                target->SetPower(power, 0);
            else
                target->SetPower(power, target->GetMaxPower(power));
            success = true;
            message = "Health and primary power restored.";
        }
    }
    else if (action == "REPAIR")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_GEAR_REPAIR))
            message = "Missing gear-repair permission.";
        else
        {
            success = DispatchCommand(requester, "gear repair " + target->GetName());
            message = "Repair command dispatched.";
        }
    }
    else if (action == "MAX_SKILLS")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_MAXSKILL))
            message = "Missing max-skill permission.";
        else
        {
            target->UpdateSkillsToMaxSkillsForLevel();
            success = true;
            message = "Level-scaled skills maximized.";
        }
    }
    else if (action == "LEARN_SPELL" || action == "LEARN_SPELL_RANKS")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_LEARN))
            message = "Missing spell-learning permission.";
        else
        {
            uint32 const spellId = static_cast<uint32>(std::strtoul(value.c_str(), nullptr, 10));
            SpellInfo const* spell = spellId ? sSpellMgr->GetSpellInfo(spellId) : nullptr;
            if (!spell || !SpellMgr::IsSpellValid(spell))
                message = "That is not a valid learnable spell ID.";
            else
            {
                if (action == "LEARN_SPELL_RANKS")
                {
                    uint32 nextSpellId = sSpellMgr->GetFirstSpellInChain(spellId);
                    target->learnSpell(nextSpellId, false);
                    while ((nextSpellId = sSpellMgr->GetNextSpellInChain(nextSpellId)))
                        target->learnSpell(nextSpellId, false);
                }
                else
                    target->learnSpell(spellId, false);
                success = true;
                message = action == "LEARN_SPELL_RANKS" ? "All ranks in the spell chain learned." : "Spell learned.";
            }
        }
    }
    else if (action == "UNLEARN_SPELL")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_UNLEARN))
            message = "Missing spell-unlearning permission.";
        else
        {
            uint32 const spellId = static_cast<uint32>(std::strtoul(value.c_str(), nullptr, 10));
            SpellInfo const* spell = spellId ? sSpellMgr->GetSpellInfo(spellId) : nullptr;
            if (!spell || !SpellMgr::IsSpellValid(spell))
                message = "That is not a valid spell ID.";
            else if (!target->HasSpell(spellId))
                message = "The managed player does not know that exact spell rank.";
            else
            {
                target->removeSpell(spellId, SPEC_MASK_ALL, false);
                success = true;
                message = "Spell rank unlearned.";
            }
        }
    }
    else if (action == "LEARN_CLASS_SPELLS")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_LEARN))
            message = "Missing spell-learning permission.";
        else if (!sChrClassesStore.LookupEntry(target->getClass()))
            message = "The managed player does not have a valid class.";
        else
        {
            uint32 learned = 0;
            if (PlayerInfo const* info = sObjectMgr->GetPlayerInfo(target->getRace(), target->getClass()))
            {
                for (uint32 spellId : info->customSpells)
                {
                    if (!target->HasSpell(spellId))
                    {
                        target->learnSpell(spellId, false);
                        ++learned;
                    }
                }
            }

            bool hadNew;
            do
            {
                hadNew = false;
                for (Trainer::Trainer const* trainer : sObjectMgr->GetClassTrainers(target->getClass()))
                {
                    if (!trainer->IsTrainerValidForPlayer(target))
                        continue;

                    for (Trainer::Spell const& trainerSpell : trainer->GetSpells())
                    {
                        if (!trainer->CanTeachSpell(target, &trainerSpell))
                            continue;

                        if (trainerSpell.IsCastable())
                            target->CastSpell(target, trainerSpell.SpellId, true);
                        else
                            target->learnSpell(trainerSpell.SpellId, false);

                        ++learned;
                        hadNew = true;
                    }
                }
            } while (hadNew);

            target->learnQuestRewardedSpells();
            success = true;
            message = "Rebuilt the normal spellbook and learned " + std::to_string(learned) + " missing baseline/class-trainer spell(s).";
        }
    }
    else if (action == "CLEAR_COOLDOWNS")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_COOLDOWN))
            message = "Missing cooldown permission.";
        else
        {
            target->RemoveAllSpellCooldown();
            success = true;
            message = "Spell cooldowns cleared.";
        }
    }
    else if (action == "COMBAT_STOP")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_COMBATSTOP))
            message = "Missing combat-stop permission.";
        else
        {
            success = DispatchCommand(requester, "combatstop " + target->GetName());
            message = "Combat-stop command dispatched.";
        }
    }
    else if (action == "SAVE")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_SAVE))
            message = "Missing save permission.";
        else
        {
            target->SaveToDB(false, false);
            success = true;
            message = "Character saved.";
        }
    }
    else if (action == "SUMMON")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_SUMMON))
            message = "Missing summon permission.";
        else
        {
            success = DispatchCommand(requester, "summon " + target->GetName());
            message = "Summon command dispatched.";
        }
    }
    else if (action == "APPEAR")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_APPEAR))
            message = "Missing appear permission.";
        else
        {
            success = DispatchCommand(requester, "appear " + target->GetName());
            message = "Appear command dispatched.";
        }
    }
    else if (action == "RESET_TALENTS" || action == "RESET_SPELLS" || action == "RESET_STATS")
    {
        uint32 permission = rbac::RBAC_PERM_COMMAND_RESET_TALENTS;
        std::string resetType = "talents";
        if (action == "RESET_SPELLS")
        {
            permission = rbac::RBAC_PERM_COMMAND_RESET_SPELLS;
            resetType = "spells";
        }
        else if (action == "RESET_STATS")
        {
            permission = rbac::RBAC_PERM_COMMAND_RESET_STATS;
            resetType = "stats";
        }

        if (!HasPermission(requester, permission))
            message = "Missing reset permission.";
        else
        {
            success = DispatchCommand(requester, "reset " + resetType + " " + target->GetName());
            message = "Reset command dispatched.";
        }
    }
    else if (action == "RESTORE_ITEM")
    {
        if (!HasPermission(requester, rbac::RBAC_PERM_COMMAND_ITEM_RESTORE))
            message = "Missing item-restore permission.";
        else
        {
            uint32 const recoveryId = static_cast<uint32>(std::strtoul(value.c_str(), nullptr, 10));
            CharacterDatabasePreparedStatement* statement = CharacterDatabase.GetPreparedStatement(CHAR_SEL_RECOVERY_ITEM);
            statement->SetData(0, recoveryId);
            PreparedQueryResult result = recoveryId ? CharacterDatabase.Query(statement) : nullptr;
            if (!result || !(*result)[1].Get<uint32>() || (*result)[3].Get<uint32>() != target->GetGUID().GetCounter())
                message = "That recovery record does not belong to the managed player. Use the 'Recover id' number, not the item ID in parentheses.";
            else
            {
                success = DispatchCommand(requester, "item restore " + std::to_string(recoveryId) + " " + target->GetName());
                message = success ? "Recovered item mailed to the managed player." : "AzerothCore rejected the recovery request.";
            }
        }
    }
    else
        message = "Unknown or disallowed action.";

    LOG_INFO("module", "HomebrewGM action requester={} target={} action={} value={} success={}",
        requester->GetName(), target->GetName(), action, value, success ? 1 : 0);
    SendActionResult(requester, token, success, success ? "OK" : "FAILED", message);

    if (success && action != "APPEAR" && action != "OBSERVE")
        SendAddonPacket(requester, "DETAIL", BuildDetailPayload(requester, target, token));
}

bool HandleOpcode(Player* player, std::string const& opcode, std::string const& payload)
{
    std::string const normalized = ToUpper(Trim(opcode));

    if (normalized == "HELLO")
    {
        if (!player->GetSession() || AccountMgr::IsPlayerAccount(player->GetSession()->GetSecurity()))
        {
            SendError(player, "", "PERMISSION", "Homebrew GM requires a GM account.");
            return true;
        }

        SendAddonPacket(player, "HELLO_ACK", std::string(kProtocolVersion) + kFieldSeparator + kModuleName);
        return true;
    }

    if (!player->GetSession() || AccountMgr::IsPlayerAccount(player->GetSession()->GetSecurity()))
    {
        SendError(player, "", "PERMISSION", "Homebrew GM requires a GM account.");
        return true;
    }

    if (normalized == "PING")
    {
        SendAddonPacket(player, "PONG", payload);
        return true;
    }

    if (normalized == "GET")
    {
        std::vector<std::string> const fields = Split(payload);
        if (fields.size() < 2)
        {
            SendError(player, "", "BAD_REQUEST", "The query request is incomplete.");
            return true;
        }

        std::string const request = ToUpper(Decode(fields[0]));
        std::string const token = Decode(fields[1]);
        if (request == "PLAYERS")
            SendPlayers(player, token);
        else if (request == "BOTS")
            SendBots(player, token);
        else if (request == "PLAYER" && fields.size() >= 3)
            SendPlayerDetail(player, token, fields[2]);
        else if (request == "COMMANDS")
            SendCommandCatalog(player, token);
        else
            SendError(player, token, "BAD_REQUEST", "Unknown query type.");
        return true;
    }

    if (normalized == "RUN")
    {
        RunAction(player, Split(payload));
        return true;
    }

    return false;
}

class HomebrewGMPlayerScript final : public PlayerScript
{
public:
    HomebrewGMPlayerScript() : PlayerScript("HomebrewGMPlayerScript") { }

    bool TryHandle(Player* player, uint32 language, std::string& message)
    {
        if (!IsEnabled() || !player)
            return false;

        std::string payload;
        if (!ExtractPayload(language, message, payload))
            return false;

        if (ConsoleLogsEnabled())
            LOG_INFO("module", "HomebrewGM RX [{}]", payload);

        std::pair<std::string, std::string> const packet = SplitOnce(payload, kFieldSeparator);
        return HandleOpcode(player, packet.first, packet.second);
    }

    bool OnPlayerCanUseChat(Player* player, uint32 /*type*/, uint32 language, std::string& message, Player* /*receiver*/) override
    {
        return !TryHandle(player, language, message);
    }

    bool OnPlayerCanUseChat(Player* player, uint32 /*type*/, uint32 language, std::string& message, Group* /*group*/) override
    {
        return !TryHandle(player, language, message);
    }

    bool OnPlayerCanUseChat(Player* player, uint32 /*type*/, uint32 language, std::string& message, Guild* /*guild*/) override
    {
        return !TryHandle(player, language, message);
    }

    bool OnPlayerCanUseChat(Player* player, uint32 /*type*/, uint32 language, std::string& message, Channel* /*channel*/) override
    {
        return !TryHandle(player, language, message);
    }

    void OnPlayerUpdate(Player* player, uint32 diff) override
    {
        if (player && player->GetSession() && !AccountMgr::IsPlayerAccount(player->GetSession()->GetSecurity()))
            UpdateObservation(player, diff);
    }

    void OnPlayerLogout(Player* player) override
    {
        ClearPendingObservation(player);
    }
};
} // namespace

void AddSC_homebrew_gm()
{
    if (IsEnabled())
    {
        LOG_INFO("server.loading", "mod-homebrew-gm loaded (protocol {})", kProtocolVersion);
        new HomebrewGMPlayerScript();
    }
}
