import { choiceValues } from './filterChoices.js'
import isValuelessPredicate from './isValuelessPredicate.js'

const NUMBER = /^[+-]?(?:\d+(?:\.\d+)?|\.\d+)$/
const CONDITION = /^(-?)([a-z0-9_]+)(?:\[([a-z0-9_]+)\])?:(.*)$/is
const COMPARISONS = { '<=': 'lteq', '>=': 'gteq', '<': 'lt', '>': 'gt', '=': 'eq' }
const BOOLEAN_VALUES = { true: 'true', false: 'false', yes: 'true', no: 'false' }
const MISSING_VALUES = ['missing', 'blank', 'null']
const MAX_GROUP_DEPTH = 10

function validateDepth(depth) {
  if (depth > MAX_GROUP_DEPTH) throw new Error(`Use at most ${MAX_GROUP_DEPTH} levels of search groups.`)
}

// Only unquoted, unescaped characters can separate conditions or list members.
function parts(input, separator, partial = false, keepSeparators = false) {
  const result = []
  let start = 0
  let quote = ''
  let escaped = false
  for (let index = 0; index < input.length; index++) {
    const char = input[index]
    if (escaped) {
      escaped = false
    } else if (char === '\\') {
      escaped = true
    } else if (quote) {
      if (char === quote) quote = ''
    } else if (char === '"' || char === "'") {
      quote = char
    } else if (separator.test(char)) {
      result.push({ text: input.slice(start, index), start })
      if (keepSeparators && !/\s/.test(char)) result.push({ text: char, start: index })
      start = index + 1
    }
  }
  if (!partial && quote) throw new Error('Close the quoted value.')
  if (!partial && escaped) throw new Error('Enter a character after the backslash.')
  result.push({ text: input.slice(start), start })
  return result
}

function decode(raw, partial = false) {
  let value = ''
  let quote = ''
  for (let index = 0; index < raw.length; index++) {
    const char = raw[index]
    if (char === '\\') {
      value += raw[++index] || ''
    } else if (quote) {
      if (char === quote) quote = ''
      else value += char
    } else if (char === '"' || char === "'") {
      quote = char
    } else if (!partial && /[():\[\]]/.test(char)) {
      throw new Error('Use quotes around values containing parentheses, colons, or brackets.')
    } else {
      value += char
    }
  }
  return value
}

function encode(value) {
  if (!value || /[\s"'\\,*<>=():\[\]]/.test(value) || MISSING_VALUES.includes(value.toLowerCase())) {
    return `"${value.replace(/["\\*]/g, '\\$&')}"`
  }
  return value
}

export { encode as encodeQueryValue }

function wildcardParts(raw, partial = false) {
  const quoted = raw.match(/^(?:"((?:\\.|[^"\\])*)"|'((?:\\.|[^'\\])*)')$/s)
  if (quoted) {
    const content = quoted[1] ?? quoted[2]
    const leading = content.startsWith('*')
    const lastToken = [...content.matchAll(/\\[\s\S]|\*/g)].at(-1)
    const trailing = lastToken?.[0] === '*' && lastToken.index === content.length - 1
    if (leading || trailing) {
      const end = trailing ? -1 : undefined
      const quote = raw[0]
      raw = `${leading ? '*' : ''}${quote}${content.slice(Number(leading), end)}${quote}${trailing ? '*' : ''}`
    }
  }
  return parts(raw, /\*/, partial)
}

export function cleanQueryInput(query) {
  let depth = 0
  let start = 0
  const fragments = []
  for (const token of parts(query, /[\s()]/, true, true)) {
    if (token.text === '(') depth++
    if (token.text !== ')') continue
    if (depth) {
      depth--
    } else {
      fragments.push(query.slice(start, token.start))
      start = token.start + 1
    }
  }
  fragments.push(query.slice(start))
  return fragments.join(' ').trim()
}

export function withQueryNames(filters) {
  const fields = Object.entries(filters).filter(([, field]) => field.scopes)
  const counts = new Map()
  for (const [key, field] of fields) {
    const name = field.query_name || key
    counts.set(name, (counts.get(name) || 0) + 1)
  }

  return Object.fromEntries(fields.map(([key, field]) => {
    const name = field.query_name || key
    // A conflicting label falls back to its unique filter key.
    const queryName = counts.get(name) === 1 && (key === name || !Object.hasOwn(filters, name)) ? name : key
    const scopes = field.query_value_lookup === 'list' ? {
      ...field.scopes, [`${key}_eq_any`]: 'is in the list', [`${key}_not_eq_all`]: 'is not in the list'
    } : field.scopes
    return [key, { ...field, queryName, scopes }]
  }))
}

function fieldFor(filters, name) {
  const queryName = name.toLowerCase()
  return Object.entries(filters).find(([, field]) => field.queryName === queryName)
}

function accepts(field, key, operator) {
  return Object.hasOwn(field.scopes, `${key}_${operator}`) ||
    (field.type === 'checkboxes' && operator === 'eq' && Object.hasOwn(field.scopes, `${key}_in`))
}

function defaultOperator(field, key) {
  if (field.type === 'checkboxes' && accepts(field, key, 'in')) return 'in'
  if (accepts(field, key, 'eq')) return 'eq'
  return Object.keys(field.scopes)[0]?.slice(key.length + 1)
}

function missingOperator(field, key, negative) {
  const statuses = negative ? ['present', 'not_null'] : ['blank', 'null']
  return statuses.find(operator => accepts(field, key, operator))
}

function choicesFor(field) {
  return (field.choices || []).map(choice =>
    Array.isArray(choice) ? [String(choice[0]), String(choice[1])] : [String(choice), String(choice)]
  )
}

function choiceCode(value, choices, key) {
  const exactCode = choices.find(([, code]) => code === value)
  if (exactCode) return exactCode[1]

  const matching = choices.filter(([label, code]) =>
    [label, label.split(' - ').at(-1), code].some(candidate => candidate.toLowerCase() === value.toLowerCase())
  )
  const codes = new Set(matching.map(([, code]) => code))
  if (codes.size === 1) return matching[0][1]
  if (codes.size > 1) throw new Error(`“${value}” matches multiple choices for ${key}. Use a choice code.`)
  if (choices.some(([, code]) => code === '__race_write_in__')) return value
  throw new Error(`“${value}” is not a choice for ${key}.`)
}

function displayChoice(value, choices, name) {
  // Show labels for database IDs when typing the label resolves to the same ID.
  if (!/^\d+$/.test(value)) return value

  const label = choices.find(([, code]) => code === value)?.[0]
  try {
    if (label && choiceCode(label, choices, name) === value) return label
  } catch {
    return value
  }
  return value
}

function validNumber(value) {
  return NUMBER.test(value) && Number.isFinite(Number(value))
}

function isFlag(field, scope) {
  return field.type === 'boolean' || isValuelessPredicate(scope)
}

function addCondition(criteria, condition, filters, ungroupableScopes) {
  const match = condition.match(CONDITION)
  if (!match) throw new Error(`Expected field:value, but found “${condition}”.`)
  const [, minus, name, explicit, raw] = match
  const matchField = fieldFor(filters, name)
  if (!matchField) throw new Error(`Unknown field “${name}”.`)
  const [key, field] = matchField
  const displayName = field.queryName
  if (!raw) throw new Error(`Enter a value for ${displayName}.`)
  if (minus && explicit) throw new Error(`Use either a leading minus or an explicit operator for ${displayName}.`)

  function validateComparison(operator) {
    if (accepts(field, key, operator)) return

    const comparison = {
      start: 'starts with', end: 'ends with', cont: 'contains', not_cont: 'does not contain'
    }[operator]
    const message = typeof comparison === 'string' ? `${field.label} does not support “${comparison}” searches.`
      : `Choose a supported comparison for ${field.label}.`
    throw new Error(message)
  }

  function add(operator, value) {
    validateComparison(operator)
    const scope = `${key}_${operator}`
    if (ungroupableScopes?.includes(scope)) {
      throw new Error(`“${displayName}” with this comparison must be outside parenthesized groups and OR conditions.`)
    }
    if (Object.hasOwn(criteria, scope)) throw new Error(`“${displayName}” already has a condition using “${operator}”.`)
    criteria[scope] = value
  }

  function readValue(operator, text) {
    if (isFlag(field, `${key}_${operator}`)) {
      if (!['1', 'true'].includes(text)) throw new Error(`Enter 1 for ${displayName}[${operator}].`)
      return '1'
    }
    if (field.type === 'checkboxes' || field.type === 'dropdown') {
      const choices = choicesFor(field)
      const readChoice = item => choiceCode(nonempty(item.text), choices, displayName)
      if (field.type === 'checkboxes' && operator !== 'eq') return parts(text, /,/).map(readChoice)
      return readChoice({ text })
    }
    if (field.query_value_lookup === 'list' && ['eq_any', 'not_eq_all'].includes(operator)) {
      return parts(text, /,/).map(item => nonempty(item.text))
    }
    const value = nonempty(text)
    if (field.type === 'number' && !validNumber(value)) throw new Error(`Enter a number for ${displayName}.`)
    return value
  }

  function nonempty(text) {
    const value = decode(text)
    if (!value.trim()) throw new Error(`Enter a value for ${displayName}.`)
    return value
  }

  if (explicit) {
    const operator = explicit.toLowerCase()
    validateComparison(operator)
    add(operator, readValue(operator, raw))
    return
  }

  const status = raw.toLowerCase()
  if (MISSING_VALUES.includes(status)) {
    const operator = missingOperator(field, key, minus)
    if (operator) {
      add(operator, '1')
      return
    }
    if (status !== 'blank' || field.type !== 'checkboxes') {
      throw new Error(`${displayName} does not support ${minus ? 'a present value' : 'missing values'}.`)
    }
  }

  if (field.type === 'boolean') {
    const operator = Object.hasOwn(BOOLEAN_VALUES, status) && BOOLEAN_VALUES[status]
    if (!operator || minus) throw new Error(`Use true, false, or missing for ${displayName}.`)
    add(operator, '1')
    return
  }

  if (field.type === 'checkboxes') {
    const operator = minus ? 'not_in' : defaultOperator(field, key)
    add(operator, readValue(operator, raw))
    return
  }

  if (field.type === 'number' && raw.includes('..')) {
    const [from, to, ...rest] = raw.split('..')
    if (minus || rest.length || !validNumber(from) || !validNumber(to) || Number(from) > Number(to)) {
      throw new Error(`Enter an ascending numeric range for ${displayName}, like 20..40.`)
    }
    add('gteq', from)
    add('lteq', to)
    return
  }

  const comparison = raw.match(/^(?:[<>]=?|=)/)?.[0]
  if (comparison) {
    if (minus) throw new Error(`Use one comparison for ${displayName}.`)
    const operator = COMPARISONS[comparison]
    add(operator, readValue(operator, raw.slice(comparison.length)))
    return
  }

  if (field.type === 'text') {
    const wildcard = wildcardParts(raw)
    if (wildcard.length > 1) {
      const leading = wildcard[0].text === ''
      const trailing = wildcard.at(-1).text === ''
      if (wildcard.length !== Number(leading) + Number(trailing) + 1 || (minus && !(leading && trailing))) {
        throw new Error(`Use wildcards only at the beginning or end of a value for ${displayName}.`)
      }
      const operator = leading && trailing ? (minus ? 'not_cont' : 'cont') : leading ? 'end' : 'start'
      add(operator, readValue(operator, wildcard[Number(leading)].text))
      return
    }
    if (field.query_value_lookup === 'list') {
      const operator = minus ? 'not_eq_all' : parts(raw, /,/).length > 1 ? 'eq_any' : 'eq'
      add(operator, readValue(operator, raw))
      return
    }
    if (minus) {
      add('not_cont', readValue('not_cont', raw))
      return
    }
  }

  if (minus) throw new Error(`${displayName} does not support a leading minus.`)
  const operator = defaultOperator(field, key)
  add(operator, readValue(operator, raw))
}

export function parseQuery(query, filters, ungroupableScopes = []) {
  const tokens = parts(query, /[\s()]/, false, true)
    .map(({ text }) => text)
    .filter(Boolean)
  let index = 0
  const current = () => tokens[index]?.toUpperCase()

  function readTerm(depth) {
    const token = tokens[index++]
    if (!token || ['AND', 'OR', ')'].includes(token.toUpperCase())) {
      throw new Error('Enter a condition or a parenthesized group.')
    }
    if (token !== '(') return { condition: token }

    const group = readGroup(depth + 1)
    if (current() !== ')') throw new Error('Close the parenthesized group.')
    index++
    return group
  }

  function readAnd(depth) {
    const terms = [readTerm(depth)]
    while (current() && current() !== 'OR' && current() !== ')') {
      if (current() === 'AND') index++
      terms.push(readTerm(depth))
    }
    return { m: 'and', terms }
  }

  function readGroup(depth) {
    validateDepth(depth)
    const branch = readAnd(depth)
    if (current() !== 'OR') return branch
    const terms = [branch]
    while (current() === 'OR') {
      index++
      terms.push(readAnd(depth))
    }
    return { m: 'or', terms }
  }

  function build(group, depth) {
    validateDepth(depth)
    const criteria = depth ? { m: group.m } : {}
    for (const term of group.terms) {
      if (term.condition) addCondition(criteria, term.condition, filters, depth ? ungroupableScopes : undefined)
      else (criteria.g ||= []).push(build(term, depth + 1))
    }
    return criteria
  }

  if (!tokens.length) return {}
  const group = readGroup(0)
  if (index < tokens.length) throw new Error('Remove the extra closing parenthesis.')
  if (group.m === 'or') return { g: [build(group, 1)] }
  return build(group, 0)
}

function formatCondition(field, key, operator, values) {
  const name = field.queryName
  const explicit = text => `${name}[${operator}]:${text}`
  const scope = `${key}_${operator}`
  if (isFlag(field, scope)) {
    if (operator === 'true' || operator === 'false') return `${name}:${operator}`
    if (operator === missingOperator(field, key, false)) return `${name}:missing`
    if (operator === missingOperator(field, key, true)) return `-${name}:missing`
    return explicit('1')
  }

  const choices = choicesFor(field)
  const text = values.map(value => encode(displayChoice(value, choices, name))).join(',')
  if (operator === defaultOperator(field, key)) return `${name}:${text}`
  if (field.query_value_lookup === 'list' && operator === 'eq_any' && values.length > 1) return `${name}:${text}`
  if (field.query_value_lookup === 'list' && operator === 'not_eq_all') return `-${name}:${text}`
  if (field.type === 'checkboxes') {
    return operator === 'not_in' ? `-${name}:${text}` : explicit(text)
  }
  if (field.type === 'text') {
    const leading = ['cont', 'not_cont', 'end'].includes(operator) ? '*' : ''
    const trailing = ['cont', 'not_cont', 'start'].includes(operator) ? '*' : ''
    if (leading || trailing) {
      const pattern = text.startsWith('"') ? `"${leading}${text.slice(1, -1)}${trailing}"` : leading + text + trailing
      return `${operator === 'not_cont' ? '-' : ''}${name}:${pattern}`
    }
  }
  const symbol = Object.keys(COMPARISONS).find(item => COMPARISONS[item] === operator)
  if (symbol) return `${name}:${symbol}${text}`
  return explicit(text)
}

export function formatQuery(criteria, filters, ungroupableScopes = []) {
  const conditions = []
  const scopes = []
  const fields = Object.entries(filters).filter(([, field]) => field.scopes)

  function formatGroups(groups, parentOperator, depth = 1) {
    if (!groups || typeof groups !== 'object' || depth > MAX_GROUP_DEPTH) return
    if (!Array.isArray(groups) && !Object.keys(groups).every(key => /^\d+$/.test(key))) return
    const members = Object.values(groups)
    if (!members.length) return
    const formatted = []
    for (const group of members) {
      if (!group || !['and', 'or'].includes(group.m)) return
      const groupConditions = []
      for (const [scope, value] of Object.entries(group)) {
        if (scope === 'm') continue
        if (ungroupableScopes.includes(scope)) return
        const condition = scope === 'g' ? formatGroups(value, group.m, depth + 1) : formatScope(scope, value)
        if (!condition) return
        if (Array.isArray(condition)) groupConditions.push(...condition)
        else groupConditions.push(condition)
      }
      if (!groupConditions.length) return
      const body = groupConditions.join(group.m === 'or' ? ' OR ' : ' ')
      // AND already binds more tightly than OR. Omitting this implicit wrapper
      // preserves the group structure when the formatted query is parsed again.
      formatted.push(group.m === 'and' && parentOperator === 'or' ? body : `(${body})`)
    }
    return formatted
  }

  function formatScope(scope, value) {
    const match = fields.find(([key, field]) =>
      scope.startsWith(`${key}_`) && accepts(field, key, scope.slice(key.length + 1))
    )
    if (!match) return

    const [key, field] = match
    const operator = scope.slice(key.length + 1)
    const values = choiceValues(value)
    if (!values.length || (values.length > 1 && field.type !== 'checkboxes' && field.query_value_lookup !== 'list')) return

    // Reuse parser validation so unsupported values stay in the existing form.
    const condition = formatCondition(field, key, operator, values)
    try {
      const parsed = choiceValues(parseQuery(condition, filters)[scope])
      const expected = isFlag(field, scope) && values[0] === 'true' ? ['1'] : values
      if (parsed.length === expected.length && parsed.every((item, index) => item === expected[index])) return condition
    } catch {
      return
    }
  }

  for (const [scope, value] of Object.entries(criteria)) {
    const condition = scope === 'g' ? formatGroups(value)?.join(' ') : formatScope(scope, value)
    if (!condition) continue
    conditions.push(condition)
    scopes.push(scope)
  }
  return { query: conditions.join(' '), scopes }
}

function valueSuggestions(field, key, explicit, negative, raw, start) {
  const statuses = []
  if (explicit) {
    if (!accepts(field, key, explicit)) return []
    if (isFlag(field, `${key}_${explicit}`)) statuses.push(['1', field.scopes[`${key}_${explicit}`]])
  } else {
    if (missingOperator(field, key, negative)) statuses.push(['missing', negative ? 'Has a value' : 'Is blank'])
    if (field.type === 'boolean' && !negative) {
      for (const status of ['true', 'false']) {
        if (accepts(field, key, status)) statuses.push([status, field.scopes[`${key}_${status}`]])
      }
    }
  }

  const suggestions = statuses
    .filter(([value]) => value.startsWith(raw.toLowerCase()))
    .map(([value, detail]) => ({ label: value, detail, text: `${value} `, start }))

  if (!explicit && !negative && (field.type === 'text' || field.type === 'number')) {
    for (const [symbol, operator] of Object.entries(COMPARISONS)) {
      if (accepts(field, key, operator) && symbol.startsWith(raw)) {
        suggestions.push({ label: symbol, detail: field.scopes[`${key}_${operator}`], text: symbol, start })
      }
    }
  }

  const scope = explicit || (negative ? 'not_in' : defaultOperator(field, key))
  if (!scope || !accepts(field, key, scope) || isFlag(field, `${key}_${scope}`)) return suggestions
  const choices = choicesFor(field)
  if (!choices.length) return suggestions

  const listValue = field.type === 'checkboxes' && scope !== 'eq'
  const members = listValue ? parts(raw, /,/, true) : [{ text: raw, start: 0 }]
  const last = members.at(-1)
  const prefix = decode(last.text, true).toLowerCase()
  const selected = members.slice(0, -1).map(item => decode(item.text, true).toLowerCase())
  for (const [label, value] of choices) {
    const display = displayChoice(value, choices, field.queryName)
    if (selected.includes(value.toLowerCase()) || selected.includes(display.toLowerCase())) continue
    if ([label, value].some(item => item.toLowerCase().includes(prefix))) {
      suggestions.push({
        label, detail: field.label, text: encode(display) + (listValue ? '' : ' '), start: start + last.start, listValue
      })
    }
  }
  return suggestions
}

export function querySuggestions(queryBeforeCaret, filters) {
  const tokens = parts(queryBeforeCaret, /[\s()]/, true, true)
  const { text, start } = tokens.at(-1)
  const condition = text.match(CONDITION)
  if (condition) {
    const [, minus, name, operator, raw] = condition
    const matchField = fieldFor(filters, name)
    if (!matchField || (minus && operator)) return []
    const [key, field] = matchField
    if (field.query_value_lookup === 'list' && !operator) return []
    const valueOptions = valueSuggestions(field, key, operator?.toLowerCase(), Boolean(minus), raw, start + text.length - raw.length)
    if (!raw && !minus && !operator && field.type === 'text' && !field.choices?.length) {
      const comparisons = Object.entries(field.scopes)
        .filter(([scope]) => !isFlag(field, scope))
        .map(([scope, label]) => textComparisonSuggestion(field, key, scope.slice(key.length + 1), label, start))
      return [...comparisons, ...valueOptions.filter(option => !Object.hasOwn(COMPARISONS, option.label))]
    }
    return valueOptions
  }

  const operatorPrefix = text.match(/^([a-z0-9_]+)\[([a-z0-9_]*)(?:\])?$/i)
  if (operatorPrefix) {
    const [, name, prefix] = operatorPrefix
    const matchField = fieldFor(filters, name)
    if (!matchField) return []
    const [key, field] = matchField
    return Object.entries(field.scopes)
      .map(([scope, detail]) => [scope.slice(key.length + 1), detail])
      .filter(([operator]) => operator.startsWith(prefix.toLowerCase()))
      .map(([operator, detail]) => ({ label: operator, detail, text: `${field.queryName}[${operator}]:`, start }))
  }

  function fieldSuggestions(part, offset) {
    const negative = part.startsWith('-')
    const prefix = (negative ? part.slice(1) : part).toLowerCase().replaceAll('_', ' ').trim()
    return Object.entries(filters)
      .filter(([key, field]) => field.scopes && (!negative || missingOperator(field, key, true) ||
        accepts(field, key, 'not_in') || accepts(field, key, 'not_cont')))
      .filter(([, field]) => [field.queryName.replaceAll('_', ' '), field.label].some(value => value.toLowerCase().includes(prefix)))
      .map(([, field]) => ({ label: field.label, detail: field.queryName, text: `${negative ? '-' : ''}${field.queryName}:`, start: offset, kind: 'field' }))
  }

  // A human label can contain spaces. Match the entire fragment after the last
  // condition before falling back to the current word.
  const labelStart = tokens.slice(tokens.findLastIndex(token =>
    CONDITION.test(token.text) || /^(?:AND|OR|\(|\))$/i.test(token.text)
  ) + 1)
    .find(token => token.text)?.start ?? start
  if (labelStart < start) {
    const suggestions = fieldSuggestions(queryBeforeCaret.slice(labelStart), labelStart)
    if (suggestions.length) return suggestions
  }
  return fieldSuggestions(text, start)
}

function textComparisonSuggestion(field, key, operator, label, start) {
  const fieldPrefix = `${field.queryName}:`
  const prompt = `Type a value for ${field.label}.`
  if (operator === defaultOperator(field, key)) return { label, text: fieldPrefix, start, prompt }

  const wildcards = {
    start: [fieldPrefix, '*'],
    end: [`${fieldPrefix}*`, ''],
    cont: [`${fieldPrefix}*`, '*'],
    not_cont: [`-${fieldPrefix}*`, '*']
  }
  if (Object.hasOwn(wildcards, operator)) {
    const [prefix, suffix] = wildcards[operator]
    return { label, text: prefix + suffix, start, caretOffset: prefix.length, prompt }
  }
  const comparison = Object.keys(COMPARISONS).find(symbol => COMPARISONS[symbol] === operator)
  const text = comparison ? `${fieldPrefix}${comparison}` : `${field.queryName}[${operator}]:`
  return { label, text, start, prompt }
}

export function unfinishedField(queryBeforeCaret) {
  const last = parts(queryBeforeCaret.trimEnd(), /[\s()]/, true, true).at(-1)
  if (/^-?[\p{L}\p{N}_-]+$/u.test(last.text) && !/^(?:AND|OR)$/i.test(last.text)) return last
}

export function queryValueHint(queryBeforeCaret, filters) {
  const { text } = parts(queryBeforeCaret, /[\s()]/, true).at(-1)
  const condition = text.match(CONDITION)
  if (!condition) return

  const [, , name, operator, raw] = condition
  const field = fieldFor(filters, name)?.[1]
  if (field?.type === 'checkboxes' && (!operator || /^(?:not_)?in$/i.test(operator))) return listValueHint
  if (field?.type === 'number' && (!raw || Object.hasOwn(COMPARISONS, raw))) {
    return `Type a number for ${field.label}.`
  }
  if (field?.type === 'text' && !field.choices?.length && !raw) {
    return operator ? `Type a value for ${field.label}.` : 'Choose a comparison or type a value.'
  }
}

export const listValueHint = 'Type or pick values. Separate typed values with commas.'

export function creatorSuggestionTerm(queryBeforeCaret) {
  const tokens = parts(queryBeforeCaret, /[\s()]/, true, true)
  const token = tokens.findLast(({ text }) => CONDITION.test(text) || /^(?:AND|OR|\(|\))$/i.test(text))
  const condition = token?.text.match(/^created_by(?:\[eq\])?:/i)
  if (!condition) return

  const start = token.start + condition[0].length
  const raw = queryBeforeCaret.slice(start)
  return { start, term: decode(raw, true).trim(), trailingSpace: /\s$/.test(raw) }
}

export function recordedValueSuggestionTerm(queryBeforeCaret, filters) {
  const tokens = parts(queryBeforeCaret, /[\s()]/, true, true)
  const token = tokens.findLast(({ text }) => CONDITION.test(text) || /^(?:AND|OR|\(|\))$/i.test(text))
  const condition = token?.text.match(CONDITION)
  if (!condition) return

  const [, , name, operator, raw] = condition
  const match = fieldFor(filters, name)
  if (!match?.[1].query_value_lookup || operator || wildcardParts(raw, true).length > 1) return

  const value = queryBeforeCaret.slice(token.start + token.text.length - raw.length)
  const members = parts(value, /,/, true)
  const last = members.at(-1)
  // Whitespace after a completed value begins the next condition.
  if (/\s$/.test(last.text) && last.text.trim()) return

  const term = decode(last.text, true).trim()
  if (match[1].query_value_lookup === 'name' && !term) return

  return {
    field: match[0], label: match[1].label,
    term,
    listValue: match[1].query_value_lookup === 'list',
    selected: members.slice(0, -1).map(item => decode(item.text, true).toLowerCase()),
    start: queryBeforeCaret.length - last.text.length
  }
}
