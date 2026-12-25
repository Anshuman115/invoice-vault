'use strict';

const vm = require('node:vm');
const fs = require('node:fs');
const {fixture = {}, steps} = JSON.parse(fs.readFileSync(0, 'utf8'));
const messages = [];
const events = [];
const clicks = {submit: 0, file: 0, navigation: 0};
const timers = new Map();
const delays = [];
let timerId = 0;

// Only the DOM surface used by the portal is modeled; unsupported selectors fail.
class Element {
  constructor(tag, attributes = {}, text = '') {
    this.tag = tag;
    this.attributes = attributes;
    this.text = text;
    this.children = [];
    this.parentElement = null;
    this.hidden = false;
    this.disabled = false;
    this.files = [];
    this._value = '';
    this.selectedIndex = -1;
  }

  append(...children) {
    for (const child of children) {
      child.parentElement = this;
      this.children.push(child);
    }
    return this;
  }

  get textContent() {
    return this.text + this.children.map((child) => child.textContent).join('');
  }

  get innerText() { return this.textContent; }
  get htmlFor() { return this.attributes.for || ''; }
  get options() { return this.querySelectorAll('option'); }

  get nextElementSibling() {
    if (!this.parentElement) return null;
    const siblings = this.parentElement.children;
    return siblings[siblings.indexOf(this) + 1] || null;
  }

  get value() {
    if (this.tag === 'select') return this.options[this.selectedIndex]?.value || '';
    if (this.tag === 'option') return this.attributes.value || '';
    return this._value;
  }

  set value(value) {
    if (this.tag === 'select') {
      this.selectedIndex = this.options.findIndex((option) => option.value === String(value));
    } else {
      this._value = String(value);
    }
  }

  matches(selector) {
    return selector.split(',').some((part) => {
      const match = part.trim().match(/^([a-z][a-z0-9]*)?(?:\[([a-z]+)="([^"]*)"\])?$/);
      if (!match || (!match[1] && !match[2])) {
        throw new Error(`Unsupported fixture selector: ${part}`);
      }
      return (!match[1] || this.tag === match[1]) &&
        (!match[2] || this.attributes[match[2]] === match[3]);
    });
  }

  querySelectorAll(selector) {
    const result = [];
    const visit = (parent) => {
      for (const child of parent.children) {
        if (child.matches(selector)) result.push(child);
        visit(child);
      }
    };
    visit(this);
    return result;
  }

  querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }

  closest(selector) {
    for (let element = this; element; element = element.parentElement) {
      if (element.matches(selector)) return element;
    }
    return null;
  }

  getClientRects() {
    for (let element = this; element; element = element.parentElement) {
      if (element.hidden) return [];
    }
    return [{}];
  }

  dispatchEvent(event) {
    events.push({field: this.attributes.id, type: event.type, bubbles: event.bubbles});
    return true;
  }

  click() {
    if (this.attributes.type === 'file') {
      clicks.file += 1;
      if (fixture.fileClickThrows) throw new Error('Picker failed');
      if (fixture.attachOnClick !== false) this.files = [{name: 'invoice.pdf'}];
    } else if (this.attributes.id === 'add-request') {
      if (fixture.submitClickThrows) throw new Error('Click failed');
      clicks.submit += 1;
    } else if (this.attributes.id === 'benefits-link') {
      clicks.navigation += 1;
    } else {
      throw new Error(`Unexpected fixture click: ${this.tag}`);
    }
  }
}

const body = new Element('body');
const document = {
  body,
  querySelectorAll: (selector) => body.querySelectorAll(selector),
  querySelector: (selector) => body.querySelector(selector),
  getElementById: (id) => {
    const visit = (parent) => {
      if (parent.attributes.id === id) return parent;
      for (const child of parent.children) {
        const found = visit(child);
        if (found) return found;
      }
      return null;
    };
    return visit(body);
  },
};
const scope = new Element(fixture.formMode === 'ancestor' ? 'section' : 'form');
const heading = new Element('h2', {}, 'Upload new reimbursement for tax exemption');
const select = new Element('select', {id: 'benefit'}).append(
  new Element('option', {value: ''}, 'Choose benefit'),
  new Element('option', {value: 'meal'}, 'Meal / Food Vouchers'),
  new Element('option', {value: 'fuel'}, 'Fuel & Maintenance'),
  new Element('option', {value: 'gift'}, 'Gift Vouchers'),
  new Element('option', {value: 'mobile'}, 'Mobile / Internet Reimbursement'),
);
select.value = fixture.benefit || '';
const amount = new Element('input', {id: 'amount', type: 'number'});
amount.value = fixture.amount || '';
const description = new Element('textarea', {id: 'description'});
description.value = fixture.description || '';
const file = new Element('input', {id: 'proof', type: 'file'});
if (fixture.attached) file.files = [{name: 'invoice.pdf'}];
const button = new Element(
  fixture.submitInput ? 'input' : 'button',
  {id: 'add-request', type: 'submit'},
  fixture.submitInput ? '' : 'Add Request',
);
if (fixture.submitInput) button.value = 'Add Request';
button.disabled = fixture.buttonDisabled === true;
button.hidden = fixture.buttonVisible === false;

function addControl(labelText, control) {
  if (fixture.missingField === control.attributes.id) return;
  switch (fixture.labels || 'linked') {
    case 'linked':
      scope.append(new Element('label', {for: control.attributes.id}, labelText), control);
      break;
    case 'nested':
      scope.append(new Element('label', {}, labelText).append(control));
      break;
    case 'sibling':
      scope.append(new Element('label', {}, labelText), control);
      break;
    case 'siblingContainer':
      scope.append(new Element('label', {}, labelText), new Element('span').append(control));
      break;
    case 'fallback':
      scope.append(control);
      break;
    default:
      throw new Error(`Unknown fixture label layout: ${fixture.labels}`);
  }
}

if (fixture.formMode !== 'missing' && !fixture.login) {
  scope.append(heading);
  addControl('Flexible benefit', select);
  addControl('Amount', amount);
  addControl('Description', description);
  if (fixture.missingField !== 'proof') scope.append(file);
  if (fixture.buttonPresent !== false) scope.append(button);
  body.append(scope);
}
if (fixture.login) {
  body.append(new Element('p', {}, 'Login'), new Element('input', {type: 'password'}));
}
if (fixture.benefitsLink) {
  const link = new Element('a', {id: 'benefits-link'}, 'Flexible Benefits');
  link.hidden = fixture.benefitsLinkVisible === false;
  body.append(link);
}

function remove(element) {
  if (!element.parentElement) return;
  const parent = element.parentElement;
  parent.children.splice(parent.children.indexOf(element), 1);
  element.parentElement = null;
}

function mutate(values) {
  for (const [key, value] of Object.entries(values)) {
    switch (key) {
      case 'benefit': select.value = value; break;
      case 'amount': amount.value = value; break;
      case 'description': description.value = value; break;
      case 'attached': file.files = value ? [{name: 'invoice.pdf'}] : []; break;
      case 'buttonDisabled': button.disabled = value; break;
      case 'buttonVisible': button.hidden = !value; break;
      case 'buttonPresent':
        if (value) scope.append(button);
        else remove(button);
        break;
      case 'formPresent':
        if (value) body.append(scope);
        else remove(scope);
        break;
      default: throw new Error(`Unknown fixture mutation: ${key}`);
    }
  }
}

const window = {
  InvoiceVault: {postMessage: (message) => messages.push(JSON.parse(message))},
  hostileExecuted: false,
};
const context = vm.createContext({
  window,
  document,
  Event: class Event {
    constructor(type, options) { this.type = type; this.bubbles = options.bubbles; }
  },
  setInterval: (callback, delay) => {
    const id = ++timerId;
    timers.set(id, callback);
    delays.push(delay);
    return id;
  },
  clearInterval: (id) => timers.delete(id),
  tick: () => {
    for (const [id, callback] of [...timers]) {
      if (timers.has(id)) callback();
    }
  },
});
for (const step of steps) {
  switch (step.action) {
    case 'run': vm.runInContext(step.script, context, {timeout: 1000}); break;
    case 'tick':
      for (let i = 0; i < (step.count || 1); i += 1) {
        vm.runInContext('tick()', context, {timeout: 1000});
      }
      break;
    case 'mutate': mutate(step.values); break;
    default: throw new Error(`Unknown fixture action: ${step.action}`);
  }
}
process.stdout.write(JSON.stringify({
  messages,
  events,
  clicks,
  values: {
    benefit: select.value,
    benefitLabel: select.options[select.selectedIndex]?.textContent || '',
    amount: amount.value,
    description: description.value,
    attachments: file.files.length,
  },
  activeTimers: timers.size,
  delays,
  hostileExecuted: window.hostileExecuted,
}));
